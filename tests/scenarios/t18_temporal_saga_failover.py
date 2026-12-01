#!/usr/bin/env python3
"""T18 Scenario Driver: Temporal booking saga across APP + Temporal Cloud namespace failover (0 duplicates, 0 stuck PENDING)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T18Backend(Protocol):
    def start_temporal_booking_load(self, count: int) -> str: ...
    def trigger_app_and_namespace_failover(self) -> dict[str, Any]: ...
    def wait_and_reconcile_workflows(self, run_id: str) -> dict[str, Any]: ...


def run_t18(
    env: str,
    *,
    bookings: int = 30,
    confirm: bool = False,
    backend: T18Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Start Temporal BookingSaga Load", True, 0.0, f"DRY-RUN: Submit {bookings} bookings with BOOKING_SAGA_ENGINE=temporal (workflow ID booking-<Idempotency-Key>)."),
            ScenarioStep("APP + Temporal Namespace Failover", True, 0.0, "DRY-RUN: Fail over APP to us-west-2, flip SSM workers/temporal=on (resumePolling), and move Temporal namespace to aws-us-west-2."),
            ScenarioStep("Zero Duplicates & Zero Stuck PENDING", True, 0.0, "DRY-RUN: Verify all in-flight 202 PENDING bookings settle to CONFIRMED with 0 duplicates and 0 stuck PENDING."),
        ]
        return ScenarioReport(
            test_id="T18",
            title="Temporal Booking Saga Across APP + Namespace Failover",
            env=env,
            mode="DRY-RUN (pass --confirm to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"DuplicateBookings": 0, "StuckPending": 0},
        )

    if backend is None:
        raise RuntimeError("Live AWS/Temporal backend requires deployed Phase 5 Temporal stack.")

    steps: list[ScenarioStep] = []
    run_id = backend.start_temporal_booking_load(bookings)
    fo = backend.trigger_app_and_namespace_failover()
    fo_ok = fo.get("status") == "done" and bool(fo.get("standbyWorkersResumed")) and fo.get("namespaceActiveRegion") == "aws-us-west-2"
    steps.append(
        ScenarioStep(
            "APP + Temporal Namespace Failover",
            fo_ok,
            float(fo.get("durationSeconds", 0.0)),
            f"status={fo.get('status')} workersResumed={fo.get('standbyWorkersResumed')} nsRegion={fo.get('namespaceActiveRegion')}",
        )
    )

    rec = backend.wait_and_reconcile_workflows(run_id)
    dups = int(rec.get("duplicateBookings", 0))
    stuck = int(rec.get("stuckPending", 0))
    confirmed = int(rec.get("confirmedBookings", 0))
    settled_ok = dups == 0 and stuck == 0 and confirmed == bookings
    steps.append(
        ScenarioStep(
            "Zero Duplicates & Zero Stuck PENDING",
            settled_ok,
            float(rec.get("durationSeconds", 0.0)),
            f"confirmed={confirmed}/{bookings} duplicates={dups} stuckPending={stuck} pending202Settled={rec.get('pending202Settled', 0)}",
        )
    )

    return ScenarioReport(
        test_id="T18",
        title="Temporal Booking Saga Across APP + Namespace Failover",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"ConfirmedBookings": confirmed, "DuplicateBookings": dups, "StuckPending": stuck},
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_base_parser("T18: Temporal booking saga across APP + namespace failover.")
    parser.add_argument("--bookings", type=int, default=30)
    ns = parser.parse_args(argv)
    return emit_and_exit(run_t18(ns.env, bookings=ns.bookings, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
