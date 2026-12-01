"""Unit tests for Milestone 4 tools (kafka-failback.sh, lake_catchup.py), Glue ETL, and T5/T14/T19."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools"))
sys.path.insert(0, str(REPO_ROOT / "tests" / "scenarios"))
sys.path.insert(0, str(REPO_ROOT / "glue" / "booking-daily"))

import lake_catchup  # noqa: E402
import t5_msk_unreachable as t5  # noqa: E402
import t14_cache_failover as t14  # noqa: E402
import t19_lake_etl_switchover as t19  # noqa: E402
from test_booking_daily import TestBookingDailyEtl  # noqa: E402, F401


class TestPhase4ToolsAndScenarios(unittest.TestCase):
    def test_kafka_failback_cli_dry_run_and_validation(self) -> None:
        script = REPO_ROOT / "tools" / "kafka-failback.sh"
        proc = subprocess.run(
            ["bash", str(script), "mark-ready", "--env", "stage"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(proc.returncode, 0, msg=proc.stderr)
        self.assertIn("DRY-RUN", proc.stdout)
        self.assertIn("/acme/app1/stage/us-west-2/kafka/failback-ready", proc.stdout)
        self.assertIn("Value     : true", proc.stdout)

        bad = subprocess.run(
            ["bash", str(script), "mark-ready", "--env", "invalid"],
            capture_output=True,
            text=True,
            check=False,
        )
        self.assertEqual(bad.returncode, 2)

    def test_lake_catchup_starts_drains_stops_and_records_freshness(self) -> None:
        # Dry-run default
        dry = lake_catchup.run_catchup(lake_catchup.CatchupConfig(env="dev", confirm=False))
        self.assertEqual(dry["mode"], "DRY-RUN")
        self.assertEqual(dry["status"], "planned")

        # Confirm lifecycle with simulated lag draining 50 -> 10 -> 0
        lags = iter([50, 10, 0])
        events: list[str] = []
        freshness: dict[str, str] = {}

        class FakeCatchup:
            def describe_status(self, _app: str) -> str:
                return "READY"

            def start_without_snapshot(self, app: str) -> None:
                events.append(f"start:{app}")

            def get_kafka_lag(self, _app: str) -> int:
                return next(lags)

            def stop_app(self, app: str) -> None:
                events.append(f"stop:{app}")

            def record_freshness(self, param: str, iso_ts: str) -> None:
                freshness[param] = iso_ts

        ticks = iter(float(i * 10) for i in range(20))
        res = lake_catchup.run_catchup(
            lake_catchup.CatchupConfig(env="qa", confirm=True, timeout_seconds=300, poll_interval_seconds=10),
            backend=FakeCatchup(),
            sleep_fn=lambda _s: None,
            clock_fn=lambda: next(ticks),
        )
        self.assertEqual(res["status"], "done")
        self.assertEqual(res["finalLag"], 0)
        self.assertEqual(events, ["start:acme-app1-qa-usw2-booking-lake", "stop:acme-app1-qa-usw2-booking-lake"])
        self.assertIn("/acme/app1/qa/us-west-2/data-lake/last-catchup-utc", freshness)

    def test_t5_t14_t19_dry_run_and_confirm_paths(self) -> None:
        for dry_report in (t5.run_t5("dev"), t14.run_t14("dev"), t19.run_t19("dev")):
            self.assertTrue(dry_report.overall_passed)
            self.assertIn("DRY-RUN", dry_report.to_markdown())

        class FakeT5:
            def __init__(self) -> None:
                self.active_kafka = "us-east-1"
                self.unblocked = False

            def block_primary_msk(self) -> None:
                pass

            def unblock_primary_msk(self) -> None:
                self.unblocked = True

            def move_kafka_active_region(self, target_region: str) -> None:
                self.active_kafka = target_region

            def verify_booking_events_indexed_via_standby(self) -> dict[str, Any]:
                return {"ok": True, "indexedCount": 12, "durationSeconds": 4.0}

            def get_aurora_writer_region(self) -> str:
                return "us-east-1"

            def get_dns_active_region(self) -> str:
                return "us-east-1"

        f5 = FakeT5()
        r5 = t5.run_t5("stage", confirm=True, backend=f5)
        self.assertTrue(r5.overall_passed)
        self.assertTrue(f5.unblocked)
        self.assertEqual(f5.active_kafka, "us-east-1")

        class FakeT14:
            def trigger_cache_failover(self, _target: str) -> dict[str, Any]:
                return {"status": "promoting", "durationSeconds": 2.0}

            def probe_quotes_during_promotion(self, n: int) -> dict[str, Any]:
                return {"succeeded": n, "auroraFallbacks": 8, "errors": 0, "durationSeconds": 15.0}

            def verify_cache_primary_region(self, target: str) -> bool:
                return target == "us-west-2"

        r14 = t14.run_t14("stage", samples=20, confirm=True, backend=FakeT14())
        self.assertTrue(r14.overall_passed)

        class FakeT19:
            def trigger_switchover_and_verify_lake_started(self) -> dict[str, Any]:
                return {"flinkRunning": True, "glueTriggerEnabled": True, "durationSeconds": 35.0}

            def run_glue_booking_daily(self) -> dict[str, Any]:
                return {"status": "SUCCEEDED", "durationSeconds": 40.0}

            def query_lake_reconciliation(self) -> dict[str, Any]:
                return {"eventRows": 250, "duplicateEventRows": 0, "dailyMatchesEvents": True}

        r19 = t19.run_t19("stage", confirm=True, backend=FakeT19())
        self.assertTrue(r19.overall_passed)


if __name__ == "__main__":
    unittest.main()
