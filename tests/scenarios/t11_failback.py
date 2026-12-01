#!/usr/bin/env python3
"""T11 Scenario Driver: Human-gated APP & service failback (0 data loss, warm standby cleanly restored)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T11Backend(Protocol):
    def invoke_failback(self, human_initiated: bool) -> dict[str, Any]: ...
    def verify_primary_restored_and_standby_cooled(self) -> dict[str, Any]: ...


def run_t11(
    env: str,
    *,
    confirm: bool = False,
    backend: T11Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Verify Auto-Failback Refused", True, 0.0, "DRY-RUN: Confirm failback Lambda refuses non-human invocation."),
            ScenarioStep("Human-Gated 13-Step Failback", True, 0.0, "DRY-RUN: Execute SwitchoverGlobalCluster back to us-east-1, write STATE=ON, clear latch, cool down us-west-2."),
            ScenarioStep("Verify Zero Data Loss & Warm Standby Restored", True, 0.0, "DRY-RUN: Assert 0 lost bookings, latch=CLEAR, standby ESM disabled, standby ECS at standby capacity."),
        ]
        return ScenarioReport("T11", "Human-Gated APP & Service Failback", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"LostBookings": 0, "WarmStandbyRestored": True})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 7 failover/failback stacks.")

    steps: list[ScenarioStep] = []
    refused = backend.invoke_failback(human_initiated=False)
    steps.append(ScenarioStep("Refuse Non-Human Failback", refused.get("outcome") == "refused", 0.5, f"outcome={refused.get('outcome')}"))

    fb = backend.invoke_failback(human_initiated=True)
    steps.append(ScenarioStep("Human-Gated 13-Step Failback", fb.get("outcome") == "done", float(fb.get("durationSeconds", 0.0)), f"outcome={fb.get('outcome')} steps={len(fb.get('completedSteps', []))}"))

    v = backend.verify_primary_restored_and_standby_cooled()
    lost = int(v.get("lostBookings", 0))
    ok = lost == 0 and v.get("latch") == "CLEAR" and v.get("activeRegion") == "us-east-1" and bool(v.get("warmStandbyRestored"))
    steps.append(ScenarioStep("Zero Data Loss & Warm Standby Restored", ok, 1.0, f"lostBookings={lost} latch={v.get('latch')} warmStandbyRestored={v.get('warmStandbyRestored')}"))

    return ScenarioReport(
        test_id="T11",
        title="Human-Gated APP & Service Failback",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"LostBookings": lost, "WarmStandbyRestored": bool(v.get("warmStandbyRestored"))},
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T11: Human-gated APP & service failback (0 data loss).").parse_args(argv)
    return emit_and_exit(run_t11(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
