#!/usr/bin/env python3
"""T12 Scenario Driver: Switch guard -> Both-Region OFF pages immediately; guard NEVER flips switches."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T12Backend(Protocol):
    def set_both_switches_off(self, service: str) -> None: ...
    def wait_for_guard_page(self) -> bool: ...
    def read_both_switch_states(self, service: str) -> tuple[str, str]: ...
    def restore_both_switches_on(self, service: str) -> None: ...


def run_t12(
    env: str,
    *,
    service: str = "svc-tax",
    confirm: bool = False,
    backend: T12Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Simulate Both-Region Switch OFF", True, 0.0, f"DRY-RUN: Set both us-east-1 and us-west-2 switches OFF for isolated service {service}."),
            ScenarioStep("Verify Guard Pages Immediately & Never Flips", True, 0.0, "DRY-RUN: Confirm switch-guard pages SNS [CRITICAL] AND both switches remain OFF (zero mutation)."),
            ScenarioStep("Restore Both Switches ON", True, 0.0, f"DRY-RUN: Restore both switches for {service} back to STATE=ON."),
        ]
        return ScenarioReport("T12", "Switch Guard (Both-Region OFF Pages Only)", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"GuardMutatedSwitch": False})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 2 switch-guard stack.")

    steps: list[ScenarioStep] = []
    restored = True
    mutated = False
    try:
        backend.set_both_switches_off(service)
        paged = backend.wait_for_guard_page()
        s_primary, s_standby = backend.read_both_switch_states(service)
        mutated = not (s_primary == "OFF" and s_standby == "OFF")
        steps.append(ScenarioStep("Guard Pages Immediately & Never Flips", paged and not mutated, 2.0, f"paged={paged} primary={s_primary} standby={s_standby}"))
    finally:
        try:
            backend.restore_both_switches_on(service)
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T12",
        title="Switch Guard (Both-Region OFF Pages Only)",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"GuardMutatedSwitch": mutated},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_base_parser("T12: Switch guard both-Region OFF paging test.")
    parser.add_argument("--service", default="svc-tax")
    ns = parser.parse_args(argv)
    return emit_and_exit(run_t12(ns.env, service=ns.service, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
