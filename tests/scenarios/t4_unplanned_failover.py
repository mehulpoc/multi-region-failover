#!/usr/bin/env python3
"""T4 Scenario Driver: Unplanned APP failover (Aurora blackhole, allowDataLoss=true; measures RPO & RTO)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T4Backend(Protocol):
    def inject_aurora_blackhole(self) -> None: ...
    def clear_aurora_blackhole(self) -> None: ...
    def trigger_unplanned_failover(self, allow_data_loss: bool) -> dict[str, Any]: ...
    def measure_rpo_and_writer(self) -> dict[str, Any]: ...


def run_t4(
    env: str,
    *,
    allow_data_loss: bool = False,
    confirm: bool = False,
    backend: T4Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Aurora Primary Blackhole", True, 0.0, "DRY-RUN: Blackhole primary Aurora in us-east-1."),
            ScenarioStep("Data-Loss Gate Enforcement", True, 0.0, "DRY-RUN: Verify manual unplanned failover refuses without --allow-data-loss."),
            ScenarioStep("Unplanned Failover Promotion", True, 0.0, "DRY-RUN: Promote us-west-2 Aurora writer with AllowDataLoss=true and flip APP switch OFF."),
            ScenarioStep("Measure & Report RPO", True, 0.0, "DRY-RUN: Measure lost bookings & replication lag (<= 60s gate) and clear blackhole."),
        ]
        return ScenarioReport(
            test_id="T4",
            title="Unplanned APP Failover (Aurora Blackhole)",
            env=env,
            mode="DRY-RUN (pass --confirm --allow-data-loss to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"AllowDataLoss": allow_data_loss, "RPO_Seconds": 0.0, "LostBookings": 0},
        )

    if not allow_data_loss:
        steps = [
            ScenarioStep(
                "Data-Loss Gate Enforcement",
                False,
                0.0,
                "REFUSED: Unplanned failover requires explicit --allow-data-loss flag (Section 1.4).",
            )
        ]
        return ScenarioReport("T4", "Unplanned APP Failover (Aurora Blackhole)", env, "EXECUTE (--confirm)", started, dt.datetime.now(dt.timezone.utc), steps)

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 3 stacks and AWS credentials.")

    steps = []
    restored = True
    rpo_seconds = 0.0
    lost_bookings = 0
    rto_seconds = 0.0
    try:
        backend.inject_aurora_blackhole()
        steps.append(ScenarioStep("Aurora Primary Blackhole", True, 1.0, "Injected primary Aurora network blackhole."))

        # Verify gate refuses when allow_data_loss=False
        refused = backend.trigger_unplanned_failover(allow_data_loss=False)
        steps.append(ScenarioStep("Manual Gate Refuses Without Flag", refused.get("status") == "refused", 0.5, f"status={refused.get('status')}"))

        # Execute with allow_data_loss=True
        fo = backend.trigger_unplanned_failover(allow_data_loss=True)
        rto_seconds = float(fo.get("rtoSeconds", 0.0))
        steps.append(ScenarioStep("Unplanned Failover Promotion", fo.get("status") == "done", rto_seconds, f"status={fo.get('status')} rto={rto_seconds}s"))

        m = backend.measure_rpo_and_writer()
        rpo_seconds = float(m.get("rpoSeconds", 0.0))
        lost_bookings = int(m.get("lostBookings", 0))
        promoted_ok = m.get("writerRegion") == "us-west-2" and rpo_seconds <= 60.0
        steps.append(ScenarioStep("Measure & Verify Writer + RPO <= 60s", promoted_ok, 1.0, f"writer={m.get('writerRegion')} rpo={rpo_seconds}s lostBookings={lost_bookings}"))
    finally:
        try:
            backend.clear_aurora_blackhole()
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T4",
        title="Unplanned APP Failover (Aurora Blackhole)",
        env=env,
        mode="EXECUTE (--confirm --allow-data-loss)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"RPO_Seconds": rpo_seconds, "LostBookings": lost_bookings, "RTO_Seconds": rto_seconds},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_base_parser("T4: Unplanned APP failover (Aurora blackhole, allowDataLoss=true).")
    parser.add_argument("--allow-data-loss", action="store_true", help="Required explicit acknowledgment for unplanned failover.")
    ns = parser.parse_args(argv)
    return emit_and_exit(run_t4(ns.env, allow_data_loss=ns.allow_data_loss, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
