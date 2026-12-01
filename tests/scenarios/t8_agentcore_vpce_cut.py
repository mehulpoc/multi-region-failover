#!/usr/bin/env python3
"""T8 Scenario Driver: AgentCore VPC endpoint cut -> conversations resume in standby with memory caught up."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T8Backend(Protocol):
    def start_conversation_in_primary(self, conversation_id: str) -> dict[str, Any]: ...
    def cut_primary_agentcore_vpce(self) -> None: ...
    def restore_primary_agentcore_vpce(self) -> None: ...
    def resume_conversation_via_bridge(self, conversation_id: str) -> dict[str, Any]: ...


def run_t8(
    env: str,
    *,
    conversation_id: str = "conv-t8-vpce",
    confirm: bool = False,
    backend: T8Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Start Conversation in Primary", True, 0.0, f"DRY-RUN: Create quote turn in us-east-1 for {conversation_id}."),
            ScenarioStep("Cut Primary AgentCore VPC Endpoint", True, 0.0, "DRY-RUN: Block/remove us-east-1 bedrock-runtime Interface VPC Endpoint."),
            ScenarioStep("Resume in Standby with Memory Catch-Up", True, 0.0, "DRY-RUN: Verify chat-bridge falls back to us-west-2 and standby memory has full prior quote context."),
            ScenarioStep("Restore Primary VPC Endpoint", True, 0.0, "DRY-RUN: Restore us-east-1 VPC endpoint."),
        ]
        return ScenarioReport("T8", "AgentCore VPC Endpoint Cut (Standby Resume & Memory Catch-Up)", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"FallbackRegion": "us-west-2", "MemoryCaughtUp": True})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 6 AI & booking-agent stacks.")

    steps: list[ScenarioStep] = []
    restored = True
    fallback_region = ""
    caught_up = False
    try:
        prim = backend.start_conversation_in_primary(conversation_id)
        steps.append(ScenarioStep("Start Conversation in Primary", bool(prim.get("quoteId")), 1.0, f"quoteId={prim.get('quoteId')}"))

        backend.cut_primary_agentcore_vpce()
        steps.append(ScenarioStep("Cut Primary AgentCore VPC Endpoint", True, 1.0, "Blocked us-east-1 bedrock-runtime VPC endpoint."))

        resumed = backend.resume_conversation_via_bridge(conversation_id)
        fallback_region = str(resumed.get("servingRegion", ""))
        caught_up = bool(resumed.get("memoryCaughtUp")) and resumed.get("activeQuoteId") == prim.get("quoteId")
        ok = fallback_region == "us-west-2" and bool(resumed.get("fallbackUsed")) and caught_up
        steps.append(ScenarioStep("Resume in Standby with Memory Catch-Up", ok, 2.0, f"servingRegion={fallback_region} fallbackUsed={resumed.get('fallbackUsed')} memoryCaughtUp={caught_up}"))
    finally:
        try:
            backend.restore_primary_agentcore_vpce()
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T8",
        title="AgentCore VPC Endpoint Cut (Standby Resume & Memory Catch-Up)",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"FallbackRegion": fallback_region, "MemoryCaughtUp": caught_up},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T8: AgentCore VPC endpoint cut -> standby resume with memory catch-up.").parse_args(argv)
    return emit_and_exit(run_t8(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
