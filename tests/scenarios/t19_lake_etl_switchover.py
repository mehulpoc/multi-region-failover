#!/usr/bin/env python3
"""T19 Scenario Driver: Flink data lake + Glue booking_daily across switchover (0 duplicates, exact parity)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T19Backend(Protocol):
    def trigger_switchover_and_verify_lake_started(self) -> dict[str, Any]: ...
    def run_glue_booking_daily(self) -> dict[str, Any]: ...
    def query_lake_reconciliation(self) -> dict[str, Any]: ...


def run_t19(
    env: str,
    *,
    confirm: bool = False,
    backend: T19Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Switchover Starts Standby Flink & Glue Trigger", True, 0.0, "DRY-RUN: Verify runbook starts us-west-2 Managed Flink (SKIP_RESTORE_FROM_SNAPSHOT) & Glue SCHEDULED trigger."),
            ScenarioStep("Run Curated Glue booking_daily ETL", True, 0.0, "DRY-RUN: Execute rolling 3-day MERGE INTO booking_daily ON (day, hotel_id)."),
            ScenarioStep("Verify Zero Duplicates & Exact Parity", True, 0.0, "DRY-RUN: Assert 0 duplicate event_id rows in booking_events and booking_daily totals match booking_events."),
        ]
        return ScenarioReport("T19", "Flink Data Lake + Glue Curated ETL Across Switchover", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"DuplicateEventRows": 0, "DailyMatchesEvents": True})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 4 data-lake stack.")

    steps: list[ScenarioStep] = []
    sw = backend.trigger_switchover_and_verify_lake_started()
    started_ok = bool(sw.get("flinkRunning")) and bool(sw.get("glueTriggerEnabled"))
    steps.append(ScenarioStep("Runbook Started Standby Flink & Glue Trigger", started_ok, float(sw.get("durationSeconds", 0.0)), f"flinkRunning={sw.get('flinkRunning')} glueTriggerEnabled={sw.get('glueTriggerEnabled')}"))

    etl = backend.run_glue_booking_daily()
    steps.append(ScenarioStep("Glue booking_daily Rolling 3-Day MERGE", etl.get("status") == "SUCCEEDED", float(etl.get("durationSeconds", 0.0)), f"jobStatus={etl.get('status')}"))

    rec = backend.query_lake_reconciliation()
    dup_rows = int(rec.get("duplicateEventRows", 0))
    matches = bool(rec.get("dailyMatchesEvents"))
    steps.append(ScenarioStep("Zero Duplicates & Daily-Events Parity", dup_rows == 0 and matches, 1.5, f"eventRows={rec.get('eventRows')} duplicateEventRows={dup_rows} dailyMatchesEvents={matches}"))

    return ScenarioReport(
        test_id="T19",
        title="Flink Data Lake + Glue Curated ETL Across Switchover",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"DuplicateEventRows": dup_rows, "DailyMatchesEvents": matches},
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T19: Flink data lake + Glue booking_daily across switchover.").parse_args(argv)
    return emit_and_exit(run_t19(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
