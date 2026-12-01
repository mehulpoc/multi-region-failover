#!/usr/bin/env python3
"""T15 Scenario Driver: Amazon Connect Chat booking across switchover (single booking in us-west-2, memory continuity)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class ConnectChannelBackend(Protocol):
    def quote_in_primary(self, conversation_id: str, channel: str) -> dict[str, Any]: ...
    def execute_switchover(self) -> dict[str, Any]: ...
    def confirm_in_standby(self, conversation_id: str, quote_id: str, channel: str) -> dict[str, Any]: ...
    def count_bookings_for_key(self, idempotency_key: str) -> int: ...


def run_connect_channel_switchover(
    *,
    test_id: str,
    channel: str,
    env: str,
    conversation_id: str,
    confirm: bool = False,
    backend: ConnectChannelBackend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    title = f"Amazon Connect {channel.title()} Booking Across Switchover"
    if not confirm:
        steps = [
            ScenarioStep(f"Initiate {channel.title()} Quote in us-east-1", True, 0.0, f"DRY-RUN: Quote stay via Connect {channel} for {conversation_id}."),
            ScenarioStep("Planned APP Switchover", True, 0.0, "DRY-RUN: Switch writer & DNS to us-west-2 mid-conversation."),
            ScenarioStep(f"Confirm {channel.title()} Booking in us-west-2", True, 0.0, "DRY-RUN: Verify memory continuity preserved and exactly 1 booking written in us-west-2 using <conversation>-<quoteId>."),
        ]
        return ScenarioReport(test_id, title, env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"Channel": channel, "BookingsWritten": 1, "MemoryContinuity": True})

    if backend is None:
        raise RuntimeError("Live AWS/Connect backend requires deployed Phase 6 booking-agent stack.")

    steps: list[ScenarioStep] = []
    q = backend.quote_in_primary(conversation_id, channel)
    quote_id = str(q["quoteId"])
    steps.append(ScenarioStep(f"Quote in us-east-1 ({channel})", bool(quote_id), 1.0, f"quoteId={quote_id}"))

    sw = backend.execute_switchover()
    steps.append(ScenarioStep("Planned APP Switchover", sw.get("status") == "done", float(sw.get("durationSeconds", 0.0)), f"status={sw.get('status')}"))

    booked = backend.confirm_in_standby(conversation_id, quote_id, channel)
    expected_key = f"{conversation_id}-{quote_id}"
    # Retry confirmation once to verify deterministic idempotency produces exactly 1 booking
    backend.confirm_in_standby(conversation_id, quote_id, channel)
    booking_count = backend.count_bookings_for_key(expected_key)

    ok = (
        booked.get("region") == "us-west-2"
        and booked.get("idempotencyKey") == expected_key
        and bool(booked.get("memoryContinuity"))
        and booking_count == 1
    )
    steps.append(
        ScenarioStep(
            f"Single Booking in us-west-2 ({channel})",
            ok,
            2.0,
            f"region={booked.get('region')} count={booking_count} key={booked.get('idempotencyKey')} memoryContinuity={booked.get('memoryContinuity')}",
        )
    )

    return ScenarioReport(
        test_id=test_id,
        title=title,
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"Channel": channel, "BookingsWritten": booking_count, "ServingRegion": booked.get("region"), "MemoryContinuity": bool(booked.get("memoryContinuity"))},
    )


def run_t15(env: str, *, confirm: bool = False, backend: ConnectChannelBackend | None = None) -> ScenarioReport:
    return run_connect_channel_switchover(
        test_id="T15",
        channel="chat",
        env=env,
        conversation_id="conv-t15-chat",
        confirm=confirm,
        backend=backend,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T15: Amazon Connect chat booking across switchover.").parse_args(argv)
    return emit_and_exit(run_t15(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
