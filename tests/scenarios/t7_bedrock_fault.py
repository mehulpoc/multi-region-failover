#!/usr/bin/env python3
"""T7 Scenario Driver: Bedrock errors/throttling (SSM fault) -> pages only, 0 failover, local IDs preserved."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T7Backend(Protocol):
    def set_bedrock_fault(self, value: str) -> None: ...
    def probe_concierge(self) -> dict[str, Any]: ...
    def wait_for_bedrock_alarm_page(self) -> bool: ...
    def get_app_switch_state(self) -> str: ...
    def get_latch_state(self) -> str: ...


def run_t7(
    env: str,
    *,
    confirm: bool = False,
    backend: T7Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Inject SSM Bedrock Fault", True, 0.0, "DRY-RUN: Set /acme/app1/<env>/us-east-1/faults/bedrock = throttle."),
            ScenarioStep("Verify Local IDs Preserved & Paging Alarm", True, 0.0, "DRY-RUN: Confirm bedrock_errors alarm pages SNS while local Guardrail/KB/Memory IDs remain intact."),
            ScenarioStep("Verify Zero Region Failover", True, 0.0, "DRY-RUN: Assert APP switch stays STATE=ON and latch stays CLEAR."),
            ScenarioStep("Restore SSM Fault Flag", True, 0.0, "DRY-RUN: Reset faults/bedrock = off."),
        ]
        return ScenarioReport("T7", "Bedrock Errors/Throttling (Paging Only, No Failover)", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"FailoversTriggered": 0, "LocalIdsPreserved": True})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 6 AI platform stack.")

    steps: list[ScenarioStep] = []
    restored = True
    local_ids_preserved = False
    try:
        baseline = backend.probe_concierge()
        backend.set_bedrock_fault("throttle")
        faulted = backend.probe_concierge()
        local_ids_preserved = (
            faulted.get("degraded") is True
            and faulted.get("guardrailId") == baseline.get("guardrailId")
            and faulted.get("knowledgeBaseId") == baseline.get("knowledgeBaseId")
            and faulted.get("memoryId") == baseline.get("memoryId")
        )
        steps.append(ScenarioStep("Fault Injection Preserves Local IDs", local_ids_preserved, 1.0, f"degraded={faulted.get('degraded')} guardrailId={faulted.get('guardrailId')}"))

        paged = backend.wait_for_bedrock_alarm_page()
        steps.append(ScenarioStep("Bedrock Errors Alarm Pages SNS", paged, 5.0, f"paged={paged}"))

        no_failover = backend.get_app_switch_state() == "ON" and backend.get_latch_state() == "CLEAR"
        steps.append(ScenarioStep("Zero Region Failover", no_failover, 0.5, f"switch={backend.get_app_switch_state()} latch={backend.get_latch_state()}"))
    finally:
        try:
            backend.set_bedrock_fault("off")
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T7",
        title="Bedrock Errors/Throttling (Paging Only, No Failover)",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"FailoversTriggered": 0 if backend.get_app_switch_state() == "ON" else 1, "LocalIdsPreserved": local_ids_preserved},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T7: Bedrock errors/throttling via SSM fault -> pages only, never fails over.").parse_args(argv)
    return emit_and_exit(run_t7(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
