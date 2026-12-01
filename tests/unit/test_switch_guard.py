"""Unit tests for lambdas/switch-guard/handler.py (T12 read-only both-Region OFF guard)."""

from __future__ import annotations

import importlib.util
import io
import json
import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
_SPEC = importlib.util.spec_from_file_location(
    "switch_guard_handler", REPO_ROOT / "lambdas" / "switch-guard" / "handler.py"
)
assert _SPEC is not None and _SPEC.loader is not None
switch_guard = importlib.util.module_from_spec(_SPEC)
sys.modules[_SPEC.name] = switch_guard
_SPEC.loader.exec_module(switch_guard)


class FakeReadOnlyS3:
    """In-memory S3 mock that raises AssertionError if any mutating API is ever called."""

    def __init__(self, objects: dict[tuple[str, str], str], fail_all: bool = False) -> None:
        self._objects = objects
        self._fail_all = fail_all
        self.reads: list[tuple[str, str]] = []

    def get_object(self, Bucket: str, Key: str) -> dict[str, Any]:  # noqa: N803
        self.reads.append((Bucket, Key))
        if self._fail_all:
            raise ConnectionError(f"Simulated Region outage reading s3://{Bucket}/{Key}")
        if (Bucket, Key) not in self._objects:
            raise KeyError(f"Missing s3://{Bucket}/{Key}")
        return {"Body": io.BytesIO(self._objects[(Bucket, Key)].encode("utf-8"))}

    def put_object(self, **_kwargs: Any) -> None:
        raise AssertionError("T12 VIOLATION: switch-guard MUST NEVER call s3.put_object")

    def delete_object(self, **_kwargs: Any) -> None:
        raise AssertionError("T12 VIOLATION: switch-guard MUST NEVER call s3.delete_object")


class FakeSns:
    def __init__(self) -> None:
        self.published: list[dict[str, Any]] = []

    def publish(self, **kwargs: Any) -> dict[str, str]:
        self.published.append(kwargs)
        return {"MessageId": f"msg-{len(self.published)}"}


def _s3_event(bucket: str, key: str) -> dict[str, Any]:
    return {
        "Records": [
            {
                "s3": {
                    "bucket": {"name": bucket},
                    "object": {"key": key},
                }
            }
        ]
    }


class TestSwitchGuard(unittest.TestCase):
    def setUp(self) -> None:
        self.config = switch_guard.GuardConfig(
            local_bucket_region="us-west-2",
            peer_bucket_region="us-east-1",
            local_target_region="us-east-1",
            peer_target_region="us-west-2",
            peer_switch_bucket="acme-app1-dev-use1-switches",
            paging_topic_arn="arn:aws:sns:us-west-2:111122223333:acme-app1-dev-usw2-paging",
        )

    def test_both_regions_off_pages_immediately_and_never_mutates(self) -> None:
        local_s3 = FakeReadOnlyS3(
            {("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"): "STATE=OFF;v=2;by=runbook"}
        )
        peer_s3 = FakeReadOnlyS3(
            {("acme-app1-dev-use1-switches", "switch/app1/us-west-2"): "STATE=OFF;v=2;by=operator"}
        )
        sns = FakeSns()

        s3_by_region = {"us-west-2": local_s3, "us-east-1": peer_s3}
        result = switch_guard.lambda_handler(
            _s3_event("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"),
            config=self.config,
            s3_factory=s3_by_region.__getitem__,
            sns_factory=lambda _r: sns,
        )

        self.assertEqual(result["checked"], 1)
        self.assertEqual(result["paged"], 1)
        self.assertEqual(result["results"][0]["status"], "paged_both_off")
        self.assertEqual(len(sns.published), 1)
        self.assertIn("[CRITICAL] Both-Region Switch OFF: app1", sns.published[0]["Subject"])
        payload = json.loads(sns.published[0]["Message"])
        self.assertEqual(payload["action_taken"], "PAGED_ONLY_NO_SWITCH_MUTATION")
        self.assertEqual(payload["peer"]["key"], "switch/app1/us-west-2")

    def test_service_scope_url_encoded_both_off_pages_with_service_scope(self) -> None:
        local_s3 = FakeReadOnlyS3(
            {
                (
                    "acme-app1-dev-usw2-switches",
                    "switch/app1/svc-booking/us-east-1",
                ): "STATE=OFF;v=3;by=op"
            }
        )
        peer_s3 = FakeReadOnlyS3(
            {
                (
                    "acme-app1-dev-use1-switches",
                    "switch/app1/svc-booking/us-west-2",
                ): "STATE=OFF;v=4;by=op"
            }
        )
        sns = FakeSns()
        s3_by_region = {"us-west-2": local_s3, "us-east-1": peer_s3}

        result = switch_guard.lambda_handler(
            _s3_event("acme-app1-dev-usw2-switches", "switch%2Fapp1%2Fsvc-booking%2Fus-east-1"),
            config=self.config,
            s3_factory=s3_by_region.__getitem__,
            sns_factory=lambda _r: sns,
        )

        self.assertEqual(result["paged"], 1)
        self.assertIn("app1/svc-booking", sns.published[0]["Subject"])

    def test_normal_single_region_failover_does_not_page(self) -> None:
        local_s3 = FakeReadOnlyS3(
            {("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"): "STATE=OFF;v=2;by=runbook"}
        )
        peer_s3 = FakeReadOnlyS3(
            {("acme-app1-dev-use1-switches", "switch/app1/us-west-2"): "STATE=ON;v=1;by=terraform"}
        )
        sns = FakeSns()
        s3_by_region = {"us-west-2": local_s3, "us-east-1": peer_s3}

        result = switch_guard.lambda_handler(
            _s3_event("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"),
            config=self.config,
            s3_factory=s3_by_region.__getitem__,
            sns_factory=lambda _r: sns,
        )

        self.assertEqual(result["paged"], 0)
        self.assertEqual(result["results"][0]["status"], "ok")
        self.assertEqual(len(sns.published), 0)

    def test_local_on_skips_peer_read_and_non_switch_keys_ignored(self) -> None:
        local_s3 = FakeReadOnlyS3(
            {("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"): "STATE=ON;v=3;by=failback"}
        )
        peer_s3 = FakeReadOnlyS3({}, fail_all=True)
        sns = FakeSns()
        s3_by_region = {"us-west-2": local_s3, "us-east-1": peer_s3}

        ev = {
            "Records": [
                {"s3": {"bucket": {"name": "acme-app1-dev-usw2-switches"}, "object": {"key": "switch/app1/us-east-1"}}},
                {"s3": {"bucket": {"name": "acme-app1-dev-usw2-switches"}, "object": {"key": "latch/app1"}}},
            ]
        }
        result = switch_guard.lambda_handler(
            ev,
            config=self.config,
            s3_factory=s3_by_region.__getitem__,
            sns_factory=lambda _r: sns,
        )
        self.assertEqual(result["paged"], 0)
        self.assertEqual(result["results"][0]["status"], "ok")
        self.assertEqual(result["results"][1]["status"], "ignored")
        self.assertEqual(peer_s3.reads, [])

    def test_peer_region_outage_is_handled_gracefully(self) -> None:
        local_s3 = FakeReadOnlyS3(
            {("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"): "STATE=OFF;v=2;by=runbook"}
        )
        peer_s3 = FakeReadOnlyS3({}, fail_all=True)
        sns = FakeSns()
        s3_by_region = {"us-west-2": local_s3, "us-east-1": peer_s3}

        result = switch_guard.lambda_handler(
            _s3_event("acme-app1-dev-usw2-switches", "switch/app1/us-east-1"),
            config=self.config,
            s3_factory=s3_by_region.__getitem__,
            sns_factory=lambda _r: sns,
        )
        self.assertEqual(result["paged"], 0)
        self.assertEqual(result["results"][0]["status"], "peer_unreachable")
        self.assertEqual(len(sns.published), 0)

    def test_handler_source_has_zero_write_or_route53_calls(self) -> None:
        source = (REPO_ROOT / "lambdas" / "switch-guard" / "handler.py").read_text(encoding="utf-8")
        for forbidden in ("put_object", "delete_object", "route53", "change_resource_record_sets"):
            self.assertNotIn(forbidden, source, f"Found forbidden token '{forbidden}' in switch-guard handler")


if __name__ == "__main__":
    unittest.main()
