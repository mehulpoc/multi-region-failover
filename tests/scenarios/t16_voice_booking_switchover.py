#!/usr/bin/env python3
"""T16 Scenario Driver: Amazon Connect Voice / Lex V2 booking across switchover (single booking in us-west-2)."""

from __future__ import annotations

import sys
from pathlib import Path
from typing import Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, build_base_parser, emit_and_exit  # noqa: E402
from t15_chat_booking_switchover import ConnectChannelBackend, run_connect_channel_switchover  # noqa: E402


def run_t16(env: str, *, confirm: bool = False, backend: ConnectChannelBackend | None = None) -> ScenarioReport:
    return run_connect_channel_switchover(
        test_id="T16",
        channel="voice",
        env=env,
        conversation_id="conv-t16-voice",
        confirm=confirm,
        backend=backend,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T16: Amazon Connect voice/Lex booking across switchover.").parse_args(argv)
    return emit_and_exit(run_t16(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
