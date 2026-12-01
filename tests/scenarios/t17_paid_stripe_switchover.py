#!/usr/bin/env python3
"""T17 Scenario Driver: Paid load (Stripe test mode) across planned switchover (1:1 reconciliation, 0 double charges)."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T17Backend(Protocol):
    def verify_stripe_test_mode(self) -> bool: ...
    def run_paid_load_across_switchover(self) -> dict[str, Any]: ...


def reconcile_stripe_and_aurora(
    stripe_captured_intents: Sequence[str],
    aurora_confirmed_intents: Sequence[str],
    declined_intents: Sequence[str],
) -> dict[str, Any]:
    """Pure reconciliation verifying 1:1 Stripe-to-Aurora parity, 0 double charges, and declines never book."""
    seen_stripe: set[str] = set()
    double_charges: list[str] = []
    for pi in stripe_captured_intents:
        if pi in seen_stripe:
            double_charges.append(pi)
        seen_stripe.add(pi)

    seen_aurora = set(aurora_confirmed_intents)
    duplicate_bookings = len(aurora_confirmed_intents) - len(seen_aurora)
    missing_in_aurora = sorted(seen_stripe - seen_aurora)
    missing_in_stripe = sorted(seen_aurora - seen_stripe)
    declines_booked = sorted(set(declined_intents) & seen_aurora)

    passed = (
        not double_charges
        and duplicate_bookings == 0
        and not missing_in_aurora
        and not missing_in_stripe
        and not declines_booked
    )
    return {
        "passed": passed,
        "capturedCount": len(seen_stripe),
        "confirmedBookings": len(seen_aurora),
        "doubleCharges": double_charges,
        "duplicateBookings": duplicate_bookings,
        "missingInAurora": missing_in_aurora,
        "missingInStripe": missing_in_stripe,
        "declinesBooked": declines_booked,
    }


def run_t17(
    env: str,
    *,
    confirm: bool = False,
    backend: T17Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Verify Stripe Test Keys", True, 0.0, "DRY-RUN: Verify Stripe keys use pk_test_/sk_test_ policy."),
            ScenarioStep("Paid k6 Load Across Switchover", True, 0.0, "DRY-RUN: Run loadgen/journey.js with PAID_MODE=true (includes declined cards) during planned switchover."),
            ScenarioStep("1:1 Stripe-to-Aurora Reconciliation", True, 0.0, "DRY-RUN: Assert 1:1 parity, 0 double charges, 0 duplicate bookings, and declines never book."),
        ]
        return ScenarioReport(
            test_id="T17",
            title="Paid Load (Stripe Test Mode) Across Switchover",
            env=env,
            mode="DRY-RUN (pass --confirm to mutate)",
            started_at=started,
            finished_at=dt.datetime.now(dt.timezone.utc),
            steps=steps,
            metrics={"DoubleCharges": 0, "DeclinesBooked": 0, "OneToOneMatch": True},
        )

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 3 stacks and Stripe test credentials.")

    steps: list[ScenarioStep] = []
    test_mode_ok = backend.verify_stripe_test_mode()
    steps.append(ScenarioStep("Verify Stripe Test Keys", test_mode_ok, 0.1, f"stripe_test_mode={test_mode_ok}"))
    if not test_mode_ok:
        return ScenarioReport("T17", "Paid Load (Stripe Test Mode) Across Switchover", env, "EXECUTE (--confirm)", started, dt.datetime.now(dt.timezone.utc), steps)

    result = backend.run_paid_load_across_switchover()
    rec = reconcile_stripe_and_aurora(
        result.get("stripeCapturedIntents", []),
        result.get("auroraConfirmedIntents", []),
        result.get("declinedIntents", []),
    )
    steps.append(
        ScenarioStep(
            "1:1 Stripe-to-Aurora Reconciliation",
            rec["passed"],
            float(result.get("durationSeconds", 0.0)),
            (
                f"captured={rec['capturedCount']} confirmed={rec['confirmedBookings']} "
                f"doubleCharges={len(rec['doubleCharges'])} declinesBooked={len(rec['declinesBooked'])}"
            ),
        )
    )

    return ScenarioReport(
        test_id="T17",
        title="Paid Load (Stripe Test Mode) Across Switchover",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={
            "CapturedCharges": rec["capturedCount"],
            "ConfirmedBookings": rec["confirmedBookings"],
            "DoubleCharges": len(rec["doubleCharges"]),
            "DeclinesBooked": len(rec["declinesBooked"]),
            "OneToOneMatch": rec["passed"],
        },
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T17: Paid Stripe test-mode load across switchover (1:1 reconciliation).").parse_args(argv)
    return emit_and_exit(run_t17(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
