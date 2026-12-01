#!/usr/bin/env python3
"""T5 Scenario Driver: MSK unreachable in us-east-1 -> Kafka-only active-Region move; DNS & Aurora stay in us-east-1."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T5Backend(Protocol):
    def block_primary_msk(self) -> None: ...
    def unblock_primary_msk(self) -> None: ...
    def move_kafka_active_region(self, target_region: str) -> None: ...
    def verify_booking_events_indexed_via_standby(self) -> dict[str, Any]: ...
    def get_aurora_writer_region(self) -> str: ...
    def get_dns_active_region(self) -> str: ...


def run_t5(
    env: str,
    *,
    confirm: bool = False,
    backend: T5Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Block Primary MSK", True, 0.0, "DRY-RUN: Inject network block on us-east-1 MSK brokers."),
            ScenarioStep("Kafka-Only Active-Region Move", True, 0.0, "DRY-RUN: Update active-region/app1=us-west-2 in switch buckets (svc-booking polls every 30s)."),
            ScenarioStep("Verify DNS & Aurora Stay in us-east-1", True, 0.0, "DRY-RUN: Assert Aurora writer == us-east-1 and DNS == us-east-1 (zero Region failover)."),
            ScenarioStep("Restore MSK & Active Region", True, 0.0, "DRY-RUN: Unblock us-east-1 MSK and restore active-region/app1=us-east-1."),
        ]
        return ScenarioReport("T5", "MSK Unreachable (Kafka-Only Active-Region Move)", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"AuroraWriter": "us-east-1", "DnsRegion": "us-east-1"})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 4 streaming stack.")

    steps: list[ScenarioStep] = []
    restored = True
    try:
        backend.block_primary_msk()
        backend.move_kafka_active_region("us-west-2")
        steps.append(ScenarioStep("Kafka-Only Active-Region Move", True, 2.0, "Moved active-region/app1 -> us-west-2 while primary MSK blocked."))

        indexed = backend.verify_booking_events_indexed_via_standby()
        steps.append(ScenarioStep("Events Flow via Standby MSK", bool(indexed.get("ok")), float(indexed.get("durationSeconds", 0.0)), f"indexedCount={indexed.get('indexedCount')}"))

        writer = backend.get_aurora_writer_region()
        dns_reg = backend.get_dns_active_region()
        stayed = writer == "us-east-1" and dns_reg == "us-east-1"
        steps.append(ScenarioStep("DNS & Aurora Stay in us-east-1", stayed, 0.5, f"writer={writer} dns={dns_reg}"))
    finally:
        try:
            backend.unblock_primary_msk()
            backend.move_kafka_active_region("us-east-1")
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T5",
        title="MSK Unreachable (Kafka-Only Active-Region Move)",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"AuroraWriter": backend.get_aurora_writer_region(), "DnsRegion": backend.get_dns_active_region()},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T5: MSK unreachable in us-east-1 -> Kafka-only active-Region move.").parse_args(argv)
    return emit_and_exit(run_t5(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
