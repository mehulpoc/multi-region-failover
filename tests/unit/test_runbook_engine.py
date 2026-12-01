"""Unit tests for lambdas/runbook/ (aws.py, engine.py, failover.py, failback.py)."""

from __future__ import annotations

import io
import json
import sys
import types
import unittest
from pathlib import Path
from typing import Any, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "lambdas" / "runbook"))

# Provide minimal boto3/botocore stub if boto3 is not installed in local test env.
if "boto3" not in sys.modules:
    fake_boto3 = types.ModuleType("boto3")
    fake_boto3.client = lambda service, **kw: {"service": service, **kw}  # type: ignore[attr-defined]
    sys.modules["boto3"] = fake_boto3
if "botocore" not in sys.modules:
    fake_botocore = types.ModuleType("botocore")
    fake_cfg_mod = types.ModuleType("botocore.config")

    class _FakeConfig:
        def __init__(self, **kwargs: Any) -> None:
            self.kwargs = kwargs

    fake_cfg_mod.Config = _FakeConfig  # type: ignore[attr-defined]
    sys.modules["botocore"] = fake_botocore
    sys.modules["botocore.config"] = fake_cfg_mod

import aws as runbook_aws  # noqa: E402
import engine as runbook_engine  # noqa: E402
import failback as runbook_failback  # noqa: E402
import failover as runbook_failover  # noqa: E402


class FakeS3:
    def __init__(self) -> None:
        self.objects: dict[str, bytes] = {}

    def get_object(self, Bucket: str, Key: str) -> dict[str, Any]:  # noqa: N803
        if Key not in self.objects:
            raise KeyError(Key)
        return {"Body": io.BytesIO(self.objects[Key])}

    def put_object(self, Bucket: str, Key: str, Body: bytes, **_kw: Any) -> None:  # noqa: N803
        self.objects[Key] = Body


class FakeSns:
    def __init__(self) -> None:
        self.messages: list[dict[str, Any]] = []

    def publish(self, **kwargs: Any) -> dict[str, str]:
        self.messages.append(kwargs)
        return {"MessageId": f"m-{len(self.messages)}"}


class FakeLambda:
    def __init__(self) -> None:
        self.invocations: list[dict[str, Any]] = []

    def invoke(self, **kwargs: Any) -> dict[str, int]:
        self.invocations.append(kwargs)
        return {"StatusCode": 202}


class FakeFailoverOps:
    def __init__(self) -> None:
        self.standby_ok = True
        self.armed = True
        self.deploy_guard = False
        self.lag: float | None = 5.0
        self.proxy_ok = True
        self.write_path = "proxy"
        self.aurora_calls: list[bool] = []
        self.warmed: list[tuple[list[str], bool]] = []

    def check_standby_healthy(self) -> tuple[bool, str]:
        return (self.standby_ok, "ok" if self.standby_ok else "unhealthy")

    def is_auto_failover_armed(self) -> bool:
        return self.armed

    def is_deploy_guard_active(self) -> bool:
        return self.deploy_guard

    def get_aurora_replication_lag_seconds(self) -> float | None:
        return self.lag

    def warm_up_standby(self, services: Sequence[str], app_scope: bool) -> str:
        self.warmed.append((list(services), app_scope))
        return "warmed"

    def promote_aurora(self, planned: bool) -> str:
        self.aurora_calls.append(planned)
        return "promoted"

    def probe_rds_proxy_writable(self, _timeout: float) -> bool:
        return self.proxy_ok

    def set_write_path(self, mode: str) -> None:
        self.write_path = mode

    def promote_cache_non_blocking(self) -> str:
        return "cache-promoted"

    def move_temporal_namespace_optional(self) -> str:
        return "temporal-moved"

    def enable_notices_consumer(self) -> str:
        return "esm-enabled"

    def verify_standby_serving(self, _scope: str, _svc: str | None) -> tuple[bool, str]:
        return True, "verified"


class FakeFailbackOps:
    def __init__(self) -> None:
        self.kafka_ready = True
        self.cooled = False

    def check_primary_ready(self) -> tuple[bool, str]:
        return True, "ready"

    def check_aurora_in_sync(self) -> tuple[bool, str]:
        return True, "in-sync"

    def switchover_aurora_back(self) -> str:
        return "switched-back"

    def disable_standby_consumers(self) -> str:
        return "esm-disabled"

    def reset_write_path(self) -> str:
        return "proxy"

    def check_kafka_reverse_ready(self) -> tuple[bool, str]:
        return (self.kafka_ready, "ready" if self.kafka_ready else "not ready")

    def move_cache_back_non_blocking(self) -> str:
        return "cache-back"

    def move_temporal_namespace_back_optional(self) -> str:
        return "temporal-back"

    def verify_primary_serving(self) -> tuple[bool, str]:
        return True, "primary-serving"

    def cool_down_standby(self) -> str:
        self.cooled = True
        return "cooled"


def _make_config() -> runbook_engine.RunbookConfig:
    return runbook_engine.RunbookConfig(
        org="acme",
        app_short="app1",
        env="stage",
        primary_region="us-east-1",
        standby_region="us-west-2",
        switch_bucket="acme-app1-stage-usw2-switches",
        paging_topic_arn="arn:aws:sns:us-west-2:111122223333:paging",
        global_cluster_id="acme-app1-stage-aurora-global",
        standby_db_cluster_arn="arn:aws:rds:us-west-2:111122223333:cluster:standby",
        ecs_cluster_name="acme-app1-stage-usw2-cluster",
        ecs_active_desired=2,
        ecs_standby_desired=1,
        notices_esm_uuid="esm-123",
        failover_function_name="acme-app1-stage-failover",
    )


class TestRunbookEngine(unittest.TestCase):
    def test_aws_factory_blocks_forbidden_services_and_cross_region(self) -> None:
        factory = runbook_aws.StandbyAwsFactory("us-west-2")
        for forbidden in ("route53", "route53-recovery-control-config", "globalaccelerator", "events", "stepfunctions"):
            with self.assertRaises(runbook_aws.StaticStabilityError):
                factory.get_client(forbidden)
        with self.assertRaises(runbook_aws.StaticStabilityError):
            factory.get_client("s3", region_name="us-east-1")
        s3 = factory.get_client("s3")
        self.assertEqual(s3["region_name"], "us-west-2")

    def test_app_failover_executes_exact_12_steps_and_sets_latch_and_switch_off(self) -> None:
        cfg = _make_config()
        s3 = FakeS3()
        s3.objects["switch/app1/us-east-1"] = b"STATE=ON;v=1;by=terraform"
        s3.objects["latch/app1"] = b"CLEAR"
        store = runbook_engine.RunStateStore(s3, cfg.switch_bucket)
        ops = FakeFailoverOps()
        ops.proxy_ok = False  # Verify fallback to db/write-path=cluster
        sns = FakeSns()

        res = runbook_failover.run_failover(
            {"alarmData": {"alarmName": "region-impaired"}},
            config=cfg,
            store=store,
            ops=ops,
            sns_client=sns,
        )
        self.assertEqual(res["outcome"], "done")
        self.assertEqual(tuple(res["completedSteps"]), runbook_failover.APP_STEP_ORDER)
        self.assertEqual(store.get_text("latch/app1"), "SET")
        self.assertEqual(store.get_text("active-region/app1"), "us-west-2")
        self.assertIn("STATE=OFF;v=2;", store.get_text("switch/app1/us-east-1"))
        self.assertEqual(ops.write_path, "cluster")
        self.assertEqual(len(sns.messages), 1)

    def test_failover_safety_gates_refuse_disarmed_latched_deploy_guard_and_missing_flag(self) -> None:
        cfg = _make_config()
        sns = FakeSns()

        # 1. Disarmed auto-failover
        s3 = FakeS3()
        store = runbook_engine.RunStateStore(s3, cfg.switch_bucket)
        ops = FakeFailoverOps()
        ops.armed = False
        r1 = runbook_failover.run_failover({"trigger": "auto"}, config=cfg, store=store, ops=ops, sns_client=sns)
        self.assertEqual(r1["outcome"], "refused")

        # 2. Deploy guard active
        ops.armed = True
        ops.deploy_guard = True
        r2 = runbook_failover.run_failover({"trigger": "auto"}, config=cfg, store=store, ops=ops, sns_client=sns)
        self.assertEqual(r2["outcome"], "refused")

        # 3. Manual unplanned without allowDataLoss=true
        ops.deploy_guard = False
        r3 = runbook_failover.run_failover({"trigger": "manual", "planned": False}, config=cfg, store=store, ops=ops, sns_client=sns)
        self.assertEqual(r3["outcome"], "refused")

        # 4. Latch already SET blocks second auto-failover
        store.put_text("latch/app1", "SET")
        r4 = runbook_failover.run_failover({"trigger": "auto"}, config=cfg, store=store, ops=ops, sns_client=sns)
        self.assertEqual(r4["outcome"], "refused")

    def test_service_scope_failover_runs_6_steps_without_latch_or_aurora_move(self) -> None:
        cfg = _make_config()
        s3 = FakeS3()
        s3.objects["latch/app1"] = b"CLEAR"
        s3.objects["switch/app1/svc-booking/us-east-1"] = b"STATE=ON;v=1"
        store = runbook_engine.RunStateStore(s3, cfg.switch_bucket)
        ops = FakeFailoverOps()
        sns = FakeSns()

        res = runbook_failover.run_failover(
            {"scope": "service", "service": "svc-booking", "trigger": "manual"},
            config=cfg,
            store=store,
            ops=ops,
            sns_client=sns,
        )
        self.assertEqual(res["outcome"], "done")
        self.assertEqual(tuple(res["completedSteps"]), runbook_failover.SERVICE_STEP_ORDER)
        self.assertEqual(store.get_text("latch/app1"), "CLEAR")
        self.assertEqual(ops.aurora_calls, [])
        self.assertEqual(ops.write_path, "cluster")
        self.assertIn("STATE=OFF;v=2;", store.get_text("switch/app1/svc-booking/us-east-1"))

    def test_self_resume_triggers_async_reinvoke_on_low_remaining_time(self) -> None:
        cfg = _make_config()
        s3 = FakeS3()
        store = runbook_engine.RunStateStore(s3, cfg.switch_bucket)
        ops = FakeFailoverOps()
        sns = FakeSns()
        lam = FakeLambda()

        remaining = iter([60_000, 60_000, 5_000])
        res = runbook_failover.run_failover(
            {"scope": "app", "planned": True, "trigger": "manual"},
            config=cfg,
            store=store,
            ops=ops,
            sns_client=sns,
            lambda_client=lam,
            time_remaining_ms=lambda: next(remaining),
        )
        self.assertEqual(res["outcome"], "incomplete")
        self.assertTrue(res["selfResumed"])
        self.assertEqual(len(lam.invocations), 1)
        payload = json.loads(lam.invocations[0]["Payload"].decode("utf-8"))
        self.assertEqual(payload["resumeCount"], 1)
        self.assertEqual(payload["completedSteps"], ["standby_healthy", "data_loss_gate"])

    def test_failback_refuses_non_human_and_executes_exact_13_steps_with_state_on(self) -> None:
        cfg = _make_config()
        s3 = FakeS3()
        s3.objects["latch/app1"] = b"SET"
        s3.objects["switch/app1/us-east-1"] = b"STATE=OFF;v=2;by=runbook"
        store = runbook_engine.RunStateStore(s3, cfg.switch_bucket)
        ops = FakeFailbackOps()
        sns = FakeSns()

        # Non-human refused
        refused = runbook_failback.run_failback({}, config=cfg, store=store, ops=ops, sns_client=sns)
        self.assertEqual(refused["outcome"], "refused")

        # Human-initiated 13-step failback
        res = runbook_failback.run_failback(
            {"humanInitiated": True, "actor": "sre-lead"},
            config=cfg,
            store=store,
            ops=ops,
            sns_client=sns,
        )
        self.assertEqual(res["outcome"], "done")
        self.assertEqual(tuple(res["completedSteps"]), runbook_failback.FAILBACK_STEP_ORDER)
        self.assertIn("STATE=ON;v=3;", store.get_text("switch/app1/us-east-1"))
        self.assertEqual(store.get_text("latch/app1"), "CLEAR")
        self.assertEqual(store.get_text("active-region/app1"), "us-east-1")
        self.assertTrue(ops.cooled)


if __name__ == "__main__":
    unittest.main()
