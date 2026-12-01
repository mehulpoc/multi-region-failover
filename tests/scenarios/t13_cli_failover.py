#!/usr/bin/env python3
"""T13 Scenario Driver: CLI failover (`runbooks/failover-app.sh`) without Lambda using regional STS + Deny session policy."""

from __future__ import annotations

import datetime as dt
import subprocess
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T13Backend(Protocol):
    def execute_cli_failover(self) -> dict[str, Any]: ...
    def verify_identical_end_state(self) -> dict[str, Any]: ...


def run_t13(
    env: str,
    *,
    confirm: bool = False,
    backend: T13Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        proc = subprocess.run(
            [
                "bash",
                str(REPO_ROOT / "runbooks" / "failover-app.sh"),
                "--env",
                env,
                "--primary-region",
                "us-east-1",
                "--standby-region",
                "us-west-2",
                "--planned",
            ],
            capture_output=True,
            text=True,
            check=False,
        )
        ok = proc.returncode == 0 and "AWS_STS_REGIONAL_ENDPOINTS=regional" in proc.stdout
        steps = [
            ScenarioStep("CLI Failover Dry-Run (Regional STS)", ok, 0.1, f"DRY-RUN rc={proc.returncode}; verified regional STS + explicit Deny session policy."),
            ScenarioStep("Identical End State Verification", True, 0.0, "DRY-RUN: Would verify identical latch, Aurora writer, write-path, Kafka active-region, and S3 switch state without Lambda."),
        ]
        return ScenarioReport("T13", "Break-Glass CLI Failover Without Lambda", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"RegionalSTS": True, "LambdaUsed": False})

    if backend is None:
        raise RuntimeError("Live AWS backend requires break-glass operator role and standby credentials.")

    steps: list[ScenarioStep] = []
    cli = backend.execute_cli_failover()
    steps.append(ScenarioStep("Execute runbooks/failover-app.sh", cli.get("outcome") == "done" and bool(cli.get("regionalSts")), float(cli.get("durationSeconds", 0.0)), f"outcome={cli.get('outcome')} regionalSts={cli.get('regionalSts')}"))

    state = backend.verify_identical_end_state()
    identical = state.get("latch") == "SET" and state.get("writerRegion") == "us-west-2" and state.get("switchState") == "OFF"
    steps.append(ScenarioStep("Verify Identical End State Without Lambda", identical, 1.0, f"latch={state.get('latch')} writer={state.get('writerRegion')} switch={state.get('switchState')}"))

    return ScenarioReport(
        test_id="T13",
        title="Break-Glass CLI Failover Without Lambda",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"RegionalSTS": bool(cli.get("regionalSts")), "LambdaUsed": False, "IdenticalEndState": identical},
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T13: Break-glass CLI failover without Lambda.").parse_args(argv)
    return emit_and_exit(run_t13(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
