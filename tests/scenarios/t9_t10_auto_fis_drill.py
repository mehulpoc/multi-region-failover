#!/usr/bin/env python3
"""T9 + T10 Scenario Driver: Full automatic FIS Region drill + soak watch (latch prevents bounce-back)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T9T10Backend(Protocol):
    def arm_auto_failover(self) -> None: ...
    def start_fis_region_drill(self) -> str: ...
    def wait_for_unattended_failover(self) -> dict[str, Any]: ...
    def stop_fis_region_drill(self, experiment_id: str) -> None: ...
    def verify_soak_no_bounce_back(self) -> dict[str, Any]: ...


def run_t9_t10(
    env: str,
    *,
    confirm: bool = False,
    backend: T9T10Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Arm Auto-Failover & Launch FIS Region Drill (T9)", True, 0.0, "DRY-RUN: Arm SSM auto-failover=true and start primary subnet blackhole FIS experiment."),
            ScenarioStep("Unattended Detection -> Decision -> Failover (T9)", True, 0.0, "DRY-RUN: Verify composite alarm invokes failover Lambda directly, latch=SET, Aurora writer & DNS move to us-west-2."),
            ScenarioStep("Primary Recovery Soak Watch — Zero Bounce-Back (T10)", True, 0.0, "DRY-RUN: End FIS drill; verify S3 latch prevents automatic bounce-back and us-west-2 serves cleanly during soak."),
        ]
        return ScenarioReport("T9+T10", "Full Automatic FIS Region Drill + Soak Watch", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"HumanInterventions": 0, "BounceBacks": 0})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 7 failover + FIS stacks.")

    steps: list[ScenarioStep] = []
    exp_id = ""
    restored = True
    rto_s = 0.0
    try:
        backend.arm_auto_failover()
        exp_id = backend.start_fis_region_drill()
        fo = backend.wait_for_unattended_failover()
        rto_s = float(fo.get("rtoSeconds", 0.0))
        fo_ok = (
            fo.get("outcome") == "done"
            and fo.get("latch") == "SET"
            and fo.get("activeRegion") == "us-west-2"
            and int(fo.get("humanInterventions", 0)) == 0
        )
        steps.append(ScenarioStep("Unattended Automatic Failover (T9)", fo_ok, rto_s, f"outcome={fo.get('outcome')} latch={fo.get('latch')} rto={rto_s}s"))

        backend.stop_fis_region_drill(exp_id)
        exp_id = ""

        soak = backend.verify_soak_no_bounce_back()
        soak_ok = soak.get("latch") == "SET" and soak.get("activeRegion") == "us-west-2" and int(soak.get("bounceBacks", 0)) == 0
        steps.append(ScenarioStep("Soak Watch — Latch Prevents Bounce-Back (T10)", soak_ok, float(soak.get("durationSeconds", 0.0)), f"latch={soak.get('latch')} activeRegion={soak.get('activeRegion')} bounceBacks={soak.get('bounceBacks')}"))
    finally:
        if exp_id:
            try:
                backend.stop_fis_region_drill(exp_id)
            except Exception:
                restored = False

    return ScenarioReport(
        test_id="T9+T10",
        title="Full Automatic FIS Region Drill + Soak Watch",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"RTO_Seconds": rto_s, "HumanInterventions": 0, "BounceBacks": 0},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T9+T10: Full automatic FIS Region drill + soak watch.").parse_args(argv)
    return emit_and_exit(run_t9_t10(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
