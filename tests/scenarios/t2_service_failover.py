#!/usr/bin/env python3
"""T2 Scenario Driver: Single-microservice failover (svc-booking via us-west-2 write forwarding, 0 duplicates)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T2Backend(Protocol):
    def trigger_service_failover(self, service: str) -> dict[str, Any]: ...
    def verify_service_dns(self, service: str, expected_region: str) -> bool: ...
    def run_idempotent_booking_batch(self, count: int) -> dict[str, Any]: ...
    def get_app_switch_state(self) -> str: ...
    def get_latch_state(self) -> str: ...
    def restore_service_switch(self, service: str) -> None: ...


def run_t2(
    env: str,
    *,
    service: str = "svc-booking",
    bookings: int = 20,
    confirm: bool = False,
    backend: T2Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Service-Scope Failover", True, 0.0, f"DRY-RUN: Failover {service} to us-west-2 (write-path=cluster, write forwarding enabled, NO latch, NO Aurora move)."),
            ScenarioStep("DNS Isolation Check", True, 0.0, f"DRY-RUN: Verify {service} resolves to us-west-2 while APP switch remains STATE=ON and latch remains CLEAR."),
            ScenarioStep("Idempotent Write Forwarding Check", True, 0.0, f"DRY-RUN: Submit {bookings} bookings with retries; assert 0 duplicate bookings."),
            ScenarioStep("Restore Service Switch", True, 0.0, f"DRY-RUN: Restore switch/app1/{service}/us-east-1=STATE=ON."),
        ]
        return ScenarioReport(
            test_id="T2",
            title=f"Microservice Failover ({service} via Write Forwarding)",
            env=env,
            mode="DRY-RUN (pass --confirm to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"TargetService": service, "DuplicateBookings": 0},
        )

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 3 stacks and AWS credentials.")

    steps: list[ScenarioStep] = []
    restored = True
    dup_count = 0
    try:
        fo = backend.trigger_service_failover(service)
        steps.append(ScenarioStep("Service-Scope Failover", fo.get("status") == "done", float(fo.get("durationSeconds", 0.0)), f"status={fo.get('status')} write_path={fo.get('writePath')}"))

        dns_ok = backend.verify_service_dns(service, "us-west-2")
        no_app_move = backend.get_app_switch_state() == "ON" and backend.get_latch_state() == "CLEAR"
        steps.append(ScenarioStep("DNS & Scope Isolation", dns_ok and no_app_move, 1.0, f"svc_in_usw2={dns_ok} app_switch={backend.get_app_switch_state()} latch={backend.get_latch_state()}"))

        batch = backend.run_idempotent_booking_batch(bookings)
        dup_count = int(batch.get("duplicates", 0))
        batch_ok = int(batch.get("confirmed", 0)) == bookings and dup_count == 0
        steps.append(ScenarioStep("Write-Forwarding Bookings", batch_ok, float(batch.get("durationSeconds", 0.0)), f"confirmed={batch.get('confirmed')}/{bookings} duplicates={dup_count}"))
    finally:
        try:
            backend.restore_service_switch(service)
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T2",
        title=f"Microservice Failover ({service} via Write Forwarding)",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"TargetService": service, "DuplicateBookings": dup_count},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_base_parser("T2: Microservice failover (svc-booking) via us-west-2 write forwarding.")
    parser.add_argument("--service", default="svc-booking")
    parser.add_argument("--bookings", type=int, default=20)
    ns = parser.parse_args(argv)
    report = run_t2(ns.env, service=ns.service, bookings=ns.bookings, confirm=ns.confirm)
    return emit_and_exit(report, ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
