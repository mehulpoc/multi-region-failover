#!/usr/bin/env python3
"""T3 Scenario Driver: Planned APP switchover under k6 load (0 lost bookings, 0 duplicates)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T3Backend(Protocol):
    def start_k6_load(self) -> str: ...
    def trigger_planned_switchover(self) -> dict[str, Any]: ...
    def stop_k6_and_reconcile(self, run_id: str) -> dict[str, Any]: ...
    def get_aurora_writer_region(self) -> str: ...
    def get_dns_active_region(self) -> str: ...


def run_t3(
    env: str,
    *,
    confirm: bool = False,
    backend: T3Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Start k6 Load (us-east-2)", True, 0.0, "DRY-RUN: Launch loadgen/journey.js against public failover URL."),
            ScenarioStep("Planned APP Switchover", True, 0.0, "DRY-RUN: Execute zero-data-loss SwitchoverGlobalCluster + flip APP switch OFF."),
            ScenarioStep("Verify Writer & DNS in us-west-2", True, 0.0, "DRY-RUN: Assert Aurora writer == us-west-2 and DNS resolves to us-west-2."),
            ScenarioStep("Reconcile Bookings (RPO=0)", True, 0.0, "DRY-RUN: Assert 0 lost bookings and 0 duplicate bookings."),
        ]
        return ScenarioReport(
            test_id="T3",
            title="Planned APP Switchover Under k6 Load",
            env=env,
            mode="DRY-RUN (pass --confirm to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"RPO_LostBookings": 0, "DuplicateBookings": 0, "RTO_Seconds": 0.0},
        )

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 3 stacks and AWS credentials.")

    steps: list[ScenarioStep] = []
    run_id = backend.start_k6_load()
    sw = backend.trigger_planned_switchover()
    rto = float(sw.get("rtoSeconds", 0.0))
    steps.append(ScenarioStep("Planned APP Switchover", sw.get("status") == "done", rto, f"status={sw.get('status')} rto={rto}s"))

    writer = backend.get_aurora_writer_region()
    dns_reg = backend.get_dns_active_region()
    moved = writer == "us-west-2" and dns_reg == "us-west-2"
    steps.append(ScenarioStep("Writer & DNS in us-west-2", moved, 1.0, f"writer={writer} dns={dns_reg}"))

    rec = backend.stop_k6_and_reconcile(run_id)
    lost = int(rec.get("lostBookings", 0))
    dups = int(rec.get("duplicateBookings", 0))
    zero_loss = lost == 0 and dups == 0
    steps.append(ScenarioStep("Zero Lost & Zero Duplicate Bookings", zero_loss, 2.0, f"confirmed={rec.get('confirmedBookings')} lost={lost} duplicates={dups}"))

    return ScenarioReport(
        test_id="T3",
        title="Planned APP Switchover Under k6 Load",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"RPO_LostBookings": lost, "DuplicateBookings": dups, "RTO_Seconds": rto},
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T3: Planned APP switchover under k6 load (0 lost, 0 duplicates).").parse_args(argv)
    return emit_and_exit(run_t3(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
