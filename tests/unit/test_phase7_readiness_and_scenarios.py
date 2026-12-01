"""Unit tests for Milestone 7 readiness checker, runbook shell CLIs, T6/T9-T13, and run_all.py."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tools"))
sys.path.insert(0, str(REPO_ROOT / "tests" / "scenarios"))

import readiness  # noqa: E402
import run_all  # noqa: E402
import t6_lambda_outage as t6  # noqa: E402
import t9_t10_auto_fis_drill as t9_t10  # noqa: E402
import t11_failback as t11  # noqa: E402
import t12_switch_guard as t12  # noqa: E402
import t13_cli_failover as t13  # noqa: E402


class FakeReadinessBackend:
    def __init__(self, *, latch: str = "CLEAR", lake_age: float = 2.0) -> None:
        self._latch = latch
        self._lake_age = lake_age
        self.published: list[readiness.ReadinessReport] = []
        self.alerts: list[readiness.ReadinessReport] = []

    def get_app_switch_state(self) -> str:
        return "ON"

    def get_latch_state(self) -> str:
        return self._latch

    def get_auto_failover_armed(self) -> bool:
        return True

    def get_composite_alarm_state(self) -> str:
        return "OK"

    def get_canaries_running(self) -> bool:
        return True

    def get_failover_lambda_active(self) -> bool:
        return True

    def get_aurora_status(self) -> tuple[int, float]:
        return (2, 1.2)

    def get_standby_ecs_ready(self) -> bool:
        return True

    def get_deploy_guard_state(self) -> str:
        return "OK"

    def get_lake_freshness_age_days(self) -> float | None:
        return self._lake_age

    def publish_report_and_metric(self, report: readiness.ReadinessReport) -> None:
        self.published.append(report)

    def send_failure_alert(self, report: readiness.ReadinessReport) -> None:
        self.alerts.append(report)


class TestPhase7ReadinessAndScenarios(unittest.TestCase):
    def test_readiness_passes_healthy_and_alerts_on_stale_lake_or_set_latch(self) -> None:
        ok_be = FakeReadinessBackend(latch="CLEAR", lake_age=2.0)
        ok_rep = readiness.evaluate_readiness("stage", "us-west-2", ok_be)
        self.assertTrue(ok_rep.ready)
        self.assertEqual(len(ok_rep.checks), 10)
        self.assertEqual(len(ok_be.published), 1)
        self.assertEqual(len(ok_be.alerts), 0)

        bad_be = FakeReadinessBackend(latch="SET", lake_age=8.5)
        bad_rep = readiness.evaluate_readiness("stage", "us-west-2", bad_be)
        self.assertFalse(bad_rep.ready)
        self.assertEqual(len(bad_be.alerts), 1)

    def test_runbook_shell_scripts_dry_run_cleanly(self) -> None:
        p1 = subprocess.run(
            ["bash", str(REPO_ROOT / "runbooks" / "failover-app.sh"), "--env", "dev", "--primary-region", "us-east-1", "--standby-region", "us-west-2", "--planned"],
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(p1.returncode, 0, msg=p1.stderr)
        self.assertIn("DRY-RUN", p1.stdout)
        self.assertIn("AWS_STS_REGIONAL_ENDPOINTS=regional", p1.stdout)

        p2 = subprocess.run(
            ["bash", str(REPO_ROOT / "runbooks" / "failback-app.sh"), "--env", "dev", "--primary-region", "us-east-1", "--standby-region", "us-west-2"],
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(p2.returncode, 0, msg=p2.stderr)
        self.assertIn("DRY-RUN", p2.stdout)

        p3 = subprocess.run(
            ["bash", str(REPO_ROOT / "runbooks" / "lambda-outage.sh"), "enable-fallback", "--env", "dev", "--region", "us-east-1"],
            capture_output=True, text=True, check=False,
        )
        self.assertEqual(p3.returncode, 0, msg=p3.stderr)
        self.assertIn("worker/sqs-fallback -> on", p3.stdout)

    def test_t6_t9_t10_t11_t12_t13_and_full_run_all_suite_dry_run(self) -> None:
        all_ok, md = run_all.run_suite("dev", confirm=False)
        self.assertTrue(all_ok, msg=md)
        self.assertIn("20/20", md)

        # Confirmed T6
        class FakeT6:
            def start_fis_lambda_error_drill(self) -> str:
                return "exp-t6"

            def stop_fis_drill(self, _id: str) -> None:
                pass

            def verify_queue_age_alarm_paged(self) -> bool:
                return True

            def enable_worker_fallback_and_replay(self) -> dict[str, Any]:
                return {"deliveredOnce": 15, "duplicateNotices": 0, "durationSeconds": 4.0}

            def disable_worker_fallback(self) -> None:
                pass

            def get_app_switch_state(self) -> str:
                return "ON"

        self.assertTrue(t6.run_t6("stage", confirm=True, backend=FakeT6()).overall_passed)

        # Confirmed T9+T10
        class FakeT9T10:
            def arm_auto_failover(self) -> None:
                pass

            def start_fis_region_drill(self) -> str:
                return "exp-t9"

            def wait_for_unattended_failover(self) -> dict[str, Any]:
                return {"outcome": "done", "latch": "SET", "activeRegion": "us-west-2", "humanInterventions": 0, "rtoSeconds": 145.0}

            def stop_fis_region_drill(self, _id: str) -> None:
                pass

            def verify_soak_no_bounce_back(self) -> dict[str, Any]:
                return {"latch": "SET", "activeRegion": "us-west-2", "bounceBacks": 0, "durationSeconds": 60.0}

        self.assertTrue(t9_t10.run_t9_t10("stage", confirm=True, backend=FakeT9T10()).overall_passed)

        # Confirmed T11
        class FakeT11:
            def invoke_failback(self, human_initiated: bool) -> dict[str, Any]:
                if not human_initiated:
                    return {"outcome": "refused"}
                return {"outcome": "done", "completedSteps": list(range(13)), "durationSeconds": 55.0}

            def verify_primary_restored_and_standby_cooled(self) -> dict[str, Any]:
                return {"lostBookings": 0, "latch": "CLEAR", "activeRegion": "us-east-1", "warmStandbyRestored": True}

        self.assertTrue(t11.run_t11("stage", confirm=True, backend=FakeT11()).overall_passed)

        # Confirmed T12
        class FakeT12:
            def set_both_switches_off(self, _svc: str) -> None:
                pass

            def wait_for_guard_page(self) -> bool:
                return True

            def read_both_switch_states(self, _svc: str) -> tuple[str, str]:
                return ("OFF", "OFF")

            def restore_both_switches_on(self, _svc: str) -> None:
                pass

        self.assertTrue(t12.run_t12("stage", confirm=True, backend=FakeT12()).overall_passed)

        # Confirmed T13
        class FakeT13:
            def execute_cli_failover(self) -> dict[str, Any]:
                return {"outcome": "done", "regionalSts": True, "durationSeconds": 62.0}

            def verify_identical_end_state(self) -> dict[str, Any]:
                return {"latch": "SET", "writerRegion": "us-west-2", "switchState": "OFF"}

        self.assertTrue(t13.run_t13("stage", confirm=True, backend=FakeT13()).overall_passed)


if __name__ == "__main__":
    unittest.main()
