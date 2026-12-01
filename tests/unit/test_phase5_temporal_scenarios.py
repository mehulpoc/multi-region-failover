"""Unit tests for Milestone 5 Temporal scenario drivers (T18 & TP5)."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tests" / "scenarios"))

import t18_temporal_saga_failover as t18  # noqa: E402
import tp5_temporal_namespace_failover as tp5  # noqa: E402


class TestPhase5TemporalScenarios(unittest.TestCase):
    def test_dry_run_defaults_pass_and_render_markdown(self) -> None:
        for report in (t18.run_t18("qa"), tp5.run_tp5("qa")):
            self.assertTrue(report.overall_passed)
            self.assertIn("DRY-RUN", report.to_markdown())

    def test_t18_passes_with_zero_duplicates_and_fails_on_stuck_pending(self) -> None:
        class FakeT18:
            def __init__(self, stuck: int) -> None:
                self._stuck = stuck

            def start_temporal_booking_load(self, _count: int) -> str:
                return "t18-run-1"

            def trigger_app_and_namespace_failover(self) -> dict[str, Any]:
                return {
                    "status": "done",
                    "standbyWorkersResumed": True,
                    "namespaceActiveRegion": "aws-us-west-2",
                    "durationSeconds": 28.0,
                }

            def wait_and_reconcile_workflows(self, _run_id: str) -> dict[str, Any]:
                return {
                    "confirmedBookings": 20 - self._stuck,
                    "duplicateBookings": 0,
                    "stuckPending": self._stuck,
                    "pending202Settled": 4,
                    "durationSeconds": 6.0,
                }

        ok = t18.run_t18("stage", bookings=20, confirm=True, backend=FakeT18(stuck=0))
        self.assertTrue(ok.overall_passed)
        self.assertEqual(ok.metrics["StuckPending"], 0)
        self.assertEqual(ok.metrics["DuplicateBookings"], 0)

        bad = t18.run_t18("stage", bookings=20, confirm=True, backend=FakeT18(stuck=2))
        self.assertFalse(bad.overall_passed)

    def test_tp5_moves_namespace_to_standby_and_returns_cleanly(self) -> None:
        class FakeTP5:
            def __init__(self) -> None:
                self.region = "aws-us-east-1"

            def get_active_namespace_region(self) -> str:
                return self.region

            def failover_namespace(self, target_region: str) -> dict[str, Any]:
                self.region = target_region
                return {"durationSeconds": 14.0}

            def run_canary_workflow(self) -> bool:
                return True

        fake = FakeTP5()
        report = tp5.run_tp5("stage", confirm=True, backend=fake)
        self.assertTrue(report.overall_passed)
        self.assertTrue(report.restored_cleanly)
        self.assertEqual(fake.region, "aws-us-east-1")


if __name__ == "__main__":
    unittest.main()
