"""Unit tests for Milestone 3 scenario drivers (T1, T2, T3, T4, T17)."""

from __future__ import annotations

import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "tests" / "scenarios"))

import t1_broken_release as t1  # noqa: E402
import t2_service_failover as t2  # noqa: E402
import t3_planned_switchover as t3  # noqa: E402
import t4_unplanned_failover as t4  # noqa: E402
import t17_paid_stripe_switchover as t17  # noqa: E402


class TestPhase3Scenarios(unittest.TestCase):
    def test_all_drivers_default_to_dry_run_and_render_markdown(self) -> None:
        for report in (
            t1.run_t1("dev", confirm=False),
            t2.run_t2("dev", confirm=False),
            t3.run_t3("dev", confirm=False),
            t4.run_t4("dev", confirm=False),
            t17.run_t17("dev", confirm=False),
        ):
            self.assertTrue(report.overall_passed)
            md = report.to_markdown()
            self.assertIn("DRY-RUN", md)
            self.assertIn("`PASS`", md)

    def test_t1_circuit_breaker_rollback_with_zero_failover(self) -> None:
        class FakeT1:
            def get_app_switch_state(self) -> str:
                return "ON"

            def get_latch_state(self) -> str:
                return "CLEAR"

            def deploy_broken_revision(self, service: str) -> dict[str, Any]:
                return {"service": service, "revision": 42}

            def wait_for_circuit_breaker_rollback(self, _service: str) -> dict[str, Any]:
                return {"rolloutState": "FAILED", "rolledBack": True, "durationSeconds": 48.0}

        report = t1.run_t1("dev", confirm=True, backend=FakeT1())
        self.assertTrue(report.overall_passed)
        self.assertEqual(report.metrics["FailoversTriggered"], 0)

    def test_t2_service_failover_restores_switch_even_on_failure(self) -> None:
        restored_services: list[str] = []

        class FakeT2:
            def trigger_service_failover(self, _svc: str) -> dict[str, Any]:
                return {"status": "done", "writePath": "cluster", "durationSeconds": 12.0}

            def verify_service_dns(self, _svc: str, expected_region: str) -> bool:
                return expected_region == "us-west-2"

            def run_idempotent_booking_batch(self, count: int) -> dict[str, Any]:
                return {"confirmed": count, "duplicates": 0, "durationSeconds": 5.0}

            def get_app_switch_state(self) -> str:
                return "ON"

            def get_latch_state(self) -> str:
                return "CLEAR"

            def restore_service_switch(self, service: str) -> None:
                restored_services.append(service)

        report = t2.run_t2("dev", bookings=15, confirm=True, backend=FakeT2())
        self.assertTrue(report.overall_passed)
        self.assertEqual(restored_services, ["svc-booking"])

    def test_t3_planned_switchover_passes_with_rpo_zero(self) -> None:
        class FakeT3:
            def start_k6_load(self) -> str:
                return "k6-run-1"

            def trigger_planned_switchover(self) -> dict[str, Any]:
                return {"status": "done", "rtoSeconds": 42.5}

            def stop_k6_and_reconcile(self, _run_id: str) -> dict[str, Any]:
                return {"confirmedBookings": 120, "lostBookings": 0, "duplicateBookings": 0}

            def get_aurora_writer_region(self) -> str:
                return "us-west-2"

            def get_dns_active_region(self) -> str:
                return "us-west-2"

        report = t3.run_t3("stage", confirm=True, backend=FakeT3())
        self.assertTrue(report.overall_passed)
        self.assertEqual(report.metrics["RPO_LostBookings"], 0)
        self.assertEqual(report.metrics["DuplicateBookings"], 0)

    def test_t4_refuses_without_allow_data_loss_and_passes_within_60s_rpo(self) -> None:
        refused = t4.run_t4("dev", allow_data_loss=False, confirm=True)
        self.assertFalse(refused.overall_passed)
        self.assertIn("REFUSED", refused.to_markdown())

        cleared = {"done": False}

        class FakeT4:
            def inject_aurora_blackhole(self) -> None:
                pass

            def clear_aurora_blackhole(self) -> None:
                cleared["done"] = True

            def trigger_unplanned_failover(self, allow_data_loss: bool) -> dict[str, Any]:
                return {"status": "done", "rtoSeconds": 85.0} if allow_data_loss else {"status": "refused"}

            def measure_rpo_and_writer(self) -> dict[str, Any]:
                return {"writerRegion": "us-west-2", "rpoSeconds": 4.2, "lostBookings": 1}

        report = t4.run_t4("dev", allow_data_loss=True, confirm=True, backend=FakeT4())
        self.assertTrue(report.overall_passed)
        self.assertTrue(cleared["done"])
        self.assertLessEqual(report.metrics["RPO_Seconds"], 60.0)

    def test_t17_reconciles_one_to_one_and_catches_double_charges_or_booked_declines(self) -> None:
        ok = t17.reconcile_stripe_and_aurora(
            stripe_captured_intents=["pi_1", "pi_2"],
            aurora_confirmed_intents=["pi_1", "pi_2"],
            declined_intents=["pi_declined_1"],
        )
        self.assertTrue(ok["passed"])

        bad = t17.reconcile_stripe_and_aurora(
            stripe_captured_intents=["pi_1", "pi_1", "pi_2"],
            aurora_confirmed_intents=["pi_1", "pi_2", "pi_declined_1"],
            declined_intents=["pi_declined_1"],
        )
        self.assertFalse(bad["passed"])
        self.assertEqual(bad["doubleCharges"], ["pi_1"])
        self.assertEqual(bad["declinesBooked"], ["pi_declined_1"])


if __name__ == "__main__":
    unittest.main()
