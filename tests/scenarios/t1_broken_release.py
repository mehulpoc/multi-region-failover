#!/usr/bin/env python3
"""T1 Scenario Driver: Broken release deploy -> ECS circuit breaker rollback, 0 Region failover."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T1Backend(Protocol):
    def get_app_switch_state(self) -> str: ...
    def get_latch_state(self) -> str: ...
    def deploy_broken_revision(self, service: str) -> dict[str, Any]: ...
    def wait_for_circuit_breaker_rollback(self, service: str) -> dict[str, Any]: ...


def run_t1(
    env: str,
    *,
    service: str = "svc-api",
    confirm: bool = False,
    backend: T1Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Baseline Check", True, 0.0, f"DRY-RUN: Verify APP switch=ON, latch=CLEAR, {service} healthy."),
            ScenarioStep("Deploy Broken Revision", True, 0.0, f"DRY-RUN: Register bad image revision on {service} with deployment_circuit_breaker rollback=true."),
            ScenarioStep("Circuit Breaker Rollback", True, 0.0, "DRY-RUN: Verify ECS rolls back to prior healthy task definition automatically."),
            ScenarioStep("Zero Region Failover", True, 0.0, "DRY-RUN: Verify APP switch remains STATE=ON and latch remains CLEAR."),
        ]
        return ScenarioReport(
            test_id="T1",
            title="Broken Release Deploy (ECS Circuit Breaker Rollback)",
            env=env,
            mode="DRY-RUN (pass --confirm to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"Service": service, "FailoversTriggered": 0},
        )

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed 40-application ECS stack and AWS credentials.")

    steps: list[ScenarioStep] = []
    baseline_ok = backend.get_app_switch_state() == "ON" and backend.get_latch_state() == "CLEAR"
    steps.append(ScenarioStep("Baseline Check", baseline_ok, 0.1, f"switch={backend.get_app_switch_state()} latch={backend.get_latch_state()}"))
    if not baseline_ok:
        return ScenarioReport("T1", "Broken Release Deploy", env, "EXECUTE (--confirm)", started, dt.datetime.now(dt.timezone.utc), steps)

    dep = backend.deploy_broken_revision(service)
    steps.append(ScenarioStep("Deploy Broken Revision", True, 1.0, f"Started failing rollout revision={dep.get('revision')}"))

    rb = backend.wait_for_circuit_breaker_rollback(service)
    rolled_back = rb.get("rolloutState") == "FAILED" and bool(rb.get("rolledBack"))
    steps.append(ScenarioStep("Circuit Breaker Rollback", rolled_back, float(rb.get("durationSeconds", 0.0)), f"rolloutState={rb.get('rolloutState')} rolledBack={rb.get('rolledBack')}"))

    no_failover = backend.get_app_switch_state() == "ON" and backend.get_latch_state() == "CLEAR"
    steps.append(ScenarioStep("Zero Region Failover", no_failover, 0.1, f"switch={backend.get_app_switch_state()} latch={backend.get_latch_state()}"))

    return ScenarioReport(
        test_id="T1",
        title="Broken Release Deploy (ECS Circuit Breaker Rollback)",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"Service": service, "RolledBack": rolled_back, "FailoversTriggered": 0 if no_failover else 1},
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_base_parser("T1: Broken release deploy -> ECS circuit breaker rollback, 0 failover.")
    parser.add_argument("--service", default="svc-api")
    ns = parser.parse_args(argv)
    report = run_t1(ns.env, service=ns.service, confirm=ns.confirm)
    return emit_and_exit(report, ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
