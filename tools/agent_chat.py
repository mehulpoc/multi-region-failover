#!/usr/bin/env python3
"""Operator / QA CLI for testing the Booking Agent across Regions (Section 7 Milestone 6).

Supports:
  - `--local` mode: runs `agents/booking-agent/agent.py` locally with simulated dual-Region memory
    and tool gateway to prove explicit quote confirmation & `<conversation>-<quoteId>` idempotency.
  - `--endpoint <url>`: sends chat turns to a live regional `chat-bridge` / AgentCore endpoint.
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from pathlib import Path
from typing import Any, Sequence

REPO_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO_ROOT / "agents" / "booking-agent"))

import agent as booking_agent  # noqa: E402


class _LocalToolGateway:
    def __init__(self) -> None:
        self._bookings_by_key: dict[str, dict[str, Any]] = {}

    def invoke_tool(
        self, tool_name: str, payload: dict[str, Any], idempotency_key: str | None = None
    ) -> dict[str, Any]:
        if tool_name == "create_quote":
            return {
                "quoteId": "qt-cli-001",
                "hotelId": payload["hotelId"],
                "rooms": payload.get("rooms", 1),
                "totalCents": 49280,
                "currency": "USD",
            }
        if tool_name == "create_booking":
            assert idempotency_key is not None
            if idempotency_key not in self._bookings_by_key:
                self._bookings_by_key[idempotency_key] = {
                    "bookingId": f"bk-{len(self._bookings_by_key) + 1}",
                    "idempotencyKey": idempotency_key,
                    "quoteId": payload["quoteId"],
                    "status": "CONFIRMED",
                }
            return self._bookings_by_key[idempotency_key]
        raise ValueError(tool_name)


def run_local_demo(conversation_id: str, hotel_id: str, guest_email: str, confirm_quote: bool) -> dict[str, Any]:
    east_mem = booking_agent.InMemoryStore("us-east-1")
    west_mem = booking_agent.InMemoryStore("us-west-2")
    gateway = _LocalToolGateway()

    east_agent = booking_agent.BookingAgentRuntime(
        "us-east-1", booking_agent.DualRegionMemoryClient(east_mem, west_mem), gateway
    )
    west_agent = booking_agent.BookingAgentRuntime(
        "us-west-2", booking_agent.DualRegionMemoryClient(west_mem, east_mem), gateway
    )

    quoted = east_agent.quote_stay(conversation_id, hotel_id=hotel_id)
    quote_id = quoted["quote"]["quoteId"]

    if not confirm_quote:
        return {"step": "quoted", "quote": quoted, "booked": False}

    # Confirm in standby Region (simulating cross-Region memory continuity)
    booked = west_agent.confirm_and_book(
        conversation_id, quote_id, guest_email, user_confirmed=True
    )
    return {"step": "booked", "quotedIn": "us-east-1", "confirmedIn": "us-west-2", "result": booked}


def send_live_turn(endpoint: str, conversation_id: str, utterance: str, channel: str) -> dict[str, Any]:
    req = urllib.request.Request(
        endpoint,
        data=json.dumps({"conversationId": conversation_id, "utterance": utterance, "channel": channel}).encode("utf-8"),
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=20) as resp:  # noqa: S310
        return json.loads(resp.read().decode("utf-8"))


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Multi-Region Booking Agent chat CLI.")
    parser.add_argument("--conversation-id", default="conv-demo-1")
    parser.add_argument("--hotel-id", default="hotel-1")
    parser.add_argument("--guest-email", default="guest@example.com")
    parser.add_argument("--confirm-quote", action="store_true")
    parser.add_argument("--endpoint", default="")
    parser.add_argument("--utterance", default="Quote a deluxe room for 2 nights")
    parser.add_argument("--channel", default="chat", choices=("chat", "voice"))
    parser.add_argument("--local", action="store_true", help="Run local dual-Region simulation.")
    ns = parser.parse_args(argv)

    if ns.local or not ns.endpoint:
        out = run_local_demo(ns.conversation_id, ns.hotel_id, ns.guest_email, ns.confirm_quote)
    else:
        out = send_live_turn(ns.endpoint, ns.conversation_id, ns.utterance, ns.channel)

    print(json.dumps(out, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
