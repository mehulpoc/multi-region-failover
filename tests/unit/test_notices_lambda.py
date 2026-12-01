"""Unit tests for lambdas/notices/handler.py (S3 conditional-put IfNoneMatch='*' exactly-once ledger)."""

from __future__ import annotations

import importlib.util
import json
import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
_SPEC = importlib.util.spec_from_file_location(
    "notices_lambda_handler", REPO_ROOT / "lambdas" / "notices" / "handler.py"
)
assert _SPEC is not None and _SPEC.loader is not None
notices = importlib.util.module_from_spec(_SPEC)
sys.modules[_SPEC.name] = notices
_SPEC.loader.exec_module(notices)


class PreconditionFailedError(Exception):
    def __init__(self, key: str) -> None:
        super().__init__(f"PreconditionFailed: {key}")
        self.response = {
            "Error": {"Code": "PreconditionFailed"},
            "ResponseMetadata": {"HTTPStatusCode": 412},
        }


class FakeConditionalS3:
    def __init__(self) -> None:
        self.objects: dict[tuple[str, str], bytes] = {}

    def put_object(self, Bucket: str, Key: str, Body: bytes, IfNoneMatch: str | None = None, **_kwargs: Any) -> None:  # noqa: N803
        if IfNoneMatch == "*" and (Bucket, Key) in self.objects:
            raise PreconditionFailedError(Key)
        self.objects[(Bucket, Key)] = Body


class TestNoticesLambda(unittest.TestCase):
    def test_delivers_once_and_skips_duplicate_via_if_none_match_star(self) -> None:
        cfg = notices.NoticesConfig(ledger_bucket="acme-app1-dev-use1-docs", region_name="us-east-1")
        s3 = FakeConditionalS3()
        sent: list[dict[str, Any]] = []

        body = json.dumps({"eventId": "evt-100", "bookingId": "bk-100", "guestEmail": "guest@example.com"})
        event = {
            "Records": [
                {"messageId": "m-1", "body": body},
                {"messageId": "m-2", "body": body},  # Duplicate replay
            ]
        }

        res = notices.lambda_handler(
            event,
            config=cfg,
            s3_factory=lambda _r: s3,
            dispatcher=sent.append,
        )

        self.assertEqual(res["batchItemFailures"], [])
        self.assertEqual(res["summary"]["delivered"], 1)
        self.assertEqual(res["summary"]["duplicatesSkipped"], 1)
        self.assertEqual(len(sent), 1)
        self.assertIn(("acme-app1-dev-use1-docs", "notices/evt-100"), s3.objects)

    def test_partial_batch_failure_isolates_malformed_record(self) -> None:
        cfg = notices.NoticesConfig(ledger_bucket="acme-app1-dev-use1-docs")
        s3 = FakeConditionalS3()
        sent: list[dict[str, Any]] = []

        event = {
            "Records": [
                {"messageId": "good-1", "body": json.dumps({"eventId": "evt-200", "bookingId": "bk-200"})},
                {"messageId": "bad-2", "body": "{not-json"},
            ]
        }
        res = notices.lambda_handler(event, config=cfg, s3_factory=lambda _r: s3, dispatcher=sent.append)
        self.assertEqual(res["batchItemFailures"], [{"itemIdentifier": "bad-2"}])
        self.assertEqual(res["summary"]["delivered"], 1)
        self.assertEqual(res["summary"]["failed"], 1)


if __name__ == "__main__":
    unittest.main()
