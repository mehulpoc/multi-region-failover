#!/usr/bin/env python3
"""T6 Scenario Driver: Notices Lambda FIS invocation errors -> 0 Region failover, queue-age pages, svc-worker delivers once."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T6Backend(Protocol):
    def start_fis_lambda_error_drill(self) -> str: ...
    def stop_fis_drill(self, experiment_id: str) -> None: ...
    def verify_queue_age_alarm_paged(self) -> bool: ...
    def enable_worker_fallback_and_replay(self) -> dict[str, Any]: ...
    def disable_worker_fallback(self) -> None: ...
    def get_app_switch_state(self) -> str: ...


def run_t6(
    env: str,
    *,
    confirm: bool = False,
    backend: T6Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Start FIS Lambda Error Drill", True, 0.0, "DRY-RUN: Inject 100% notices Lambda invocation errors via FIS template."),
            ScenarioStep("Queue-Age Alarm Pages (0 Region Failover)", True, 0.0, "DRY-RUN: Confirm ApproximateAgeOfOldestMessage pages SNS while APP switch stays STATE=ON."),
            ScenarioStep("Enable svc-worker Fallback & Replay DLQ", True, 0.0, "DRY-RUN: Run runbooks/lambda-outage.sh enable-fallback & replay-dlq; assert notices delivered exactly once via S3 ledger."),
        ]
        return ScenarioReport("T6", "Lambda Invocation Errors (FIS) + Worker Fallback", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"FailoversTriggered": 0, "DuplicateNotices": 0})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 7 FIS & Phase 3 messaging stacks.")

    steps: list[ScenarioStep] = []
    restored = True
    exp_id = ""
    dups = 0
    try:
        exp_id = backend.start_fis_lambda_error_drill()
        paged = backend.verify_queue_age_alarm_paged()
        no_failover = backend.get_app_switch_state() == "ON"
        steps.append(ScenarioStep("Queue-Age Alarm Pages & Zero Failover", paged and no_failover, 3.0, f"paged={paged} appSwitch={backend.get_app_switch_state()}"))

        fb = backend.enable_worker_fallback_and_replay()
        dups = int(fb.get("duplicateNotices", 0))
        exact_once = int(fb.get("deliveredOnce", 0)) > 0 and dups == 0
        steps.append(ScenarioStep("Exactly-Once Delivery via svc-worker Fallback", exact_once, float(fb.get("durationSeconds", 0.0)), f"deliveredOnce={fb.get('deliveredOnce')} duplicates={dups}"))
    finally:
        try:
            if exp_id:
                backend.stop_fis_drill(exp_id)
            backend.disable_worker_fallback()
        except Exception:
            restored = False

    return ScenarioReport(
        test_id="T6",
        title="Lambda Invocation Errors (FIS) + Worker Fallback",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"FailoversTriggered": 0 if backend.get_app_switch_state() == "ON" else 1, "DuplicateNotices": dups},
        restored_cleanly=restored,
    )


def main(argv: Sequence[str] | None = None) -> int:
    ns = build_base_parser("T6: Notices Lambda FIS invocation errors + svc-worker SQS fallback.").parse_args(argv)
    return emit_and_exit(run_t6(ns.env, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
