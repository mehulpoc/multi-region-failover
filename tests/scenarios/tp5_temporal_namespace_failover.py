#!/usr/bin/env python3
"""TP5 Scenario Driver: Temporal Cloud multi-region namespace failover & failback."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class TP5Backend(Protocol):
    def get_active_namespace_region(self) -> str: ...
    def failover_namespace(self, target_region: str) -> dict[str, Any]: ...
    def run_canary_workflow(self) -> bool: ...


def run_tp5(
    env: str,
    *,
    primary_tc_region: str = "aws-us-east-1",
    standby_tc_region: str = "aws-us-west-2",
    confirm: bool = False,
    backend: TP5Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Baseline Namespace Region", True, 0.0, f"DRY-RUN: Verify Temporal Cloud namespace active in {primary_tc_region}."),
            ScenarioStep("Namespace Failover -> Standby", True, 0.0, f"DRY-RUN: Trigger Temporal Cloud failover to {standby_tc_region} and run canary workflow."),
            ScenarioStep("Namespace Failback -> Primary", True, 0.0, f"DRY-RUN: Failback Temporal Cloud namespace to {primary_tc_region} and verify canary workflow."),
        ]
        return ScenarioReport(
            test_id="TP5",
            title="Temporal Cloud Multi-Region Namespace Failover & Failback",
            env=env,
            mode="DRY-RUN (pass --confirm to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"PrimaryRegion": primary_tc_region, "StandbyRegion": standby_tc_region},
        )

    if backend is None:
        raise RuntimeError("Live Temporal Cloud backend requires deployed Phase 5 stack and API credentials.")

    steps: list[ScenarioStep] = []
    restored = True
    moved_to_standby = False
    try:
        initial = backend.get_active_namespace_region()
        baseline_ok = initial == primary_tc_region
        steps.append(ScenarioStep("Baseline Namespace Region", baseline_ok, 0.2, f"activeRegion={initial}"))
        if not baseline_ok:
            raise RuntimeError(f"Expected baseline activeRegion={primary_tc_region}, got {initial}")

        fo = backend.failover_namespace(standby_tc_region)
        moved_to_standby = backend.get_active_namespace_region() == standby_tc_region
        canary_standby = backend.run_canary_workflow() if moved_to_standby else False
        steps.append(
            ScenarioStep(
                "Namespace Failover -> Standby",
                moved_to_standby and canary_standby,
                float(fo.get("durationSeconds", 0.0)),
                f"activeRegion={backend.get_active_namespace_region()} canaryOk={canary_standby}",
            )
        )

        fb = backend.failover_namespace(primary_tc_region)
        returned = backend.get_active_namespace_region() == primary_tc_region
        moved_to_standby = not returned
        canary_primary = backend.run_canary_workflow() if returned else False
        steps.append(
            ScenarioStep(
                "Namespace Failback -> Primary",
                returned and canary_primary,
                float(fb.get("durationSeconds", 0.0)),
                f"activeRegion={backend.get_active_namespace_region()} canaryOk={canary_primary}",
            )
        )
    except Exception as exc:
        steps.append(ScenarioStep("Execution Error", False, 0.0, str(exc)))
    finally:
        if moved_to_standby:
            try:
                backend.failover_namespace(primary_tc_region)
            except Exception:
                restored = False

    return ScenarioReport(
        test_id="TP5",
        title="Temporal Cloud Multi-Region Namespace Failover & Failback",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"FinalActiveRegion": backend.get_active_namespace_region()},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("TP5: Temporal Cloud multi-region namespace failover & failback.").parse_args(argv)
    return emit_and_exit(run_tp5(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
