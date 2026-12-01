#!/usr/bin/env python3
"""T14 Scenario Driver: ElastiCache Global Datastore failover -> seamless Aurora fallback until promotion completes."""

from __future__ import annotations

import datetime as dt
import sys
from pathlib import Path
from typing import Any, Protocol, Sequence

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scenario_lib import ScenarioReport, ScenarioStep, build_base_parser, emit_and_exit  # noqa: E402


class T14Backend(Protocol):
    def trigger_cache_failover(self, target_region: str) -> dict[str, Any]: ...
    def probe_quotes_during_promotion(self, sample_count: int) -> dict[str, Any]: ...
    def verify_cache_primary_region(self, expected_region: str) -> bool: ...


def run_t14(
    env: str,
    *,
    samples: int = 30,
    confirm: bool = False,
    backend: T14Backend | None = None,
) -> ScenarioReport:
    started = dt.datetime.now(dt.timezone.utc)
    if not confirm:
        steps = [
            ScenarioStep("Promote Standby ElastiCache Global Datastore", True, 0.0, "DRY-RUN: Invoke FailoverGlobalReplicationGroup to us-west-2."),
            ScenarioStep("Seamless Aurora Fallback Under Load", True, 0.0, f"DRY-RUN: Issue {samples} quote create/read calls during promotion; assert 0 HTTP 5xx errors."),
            ScenarioStep("Verify Cache Promoted", True, 0.0, "DRY-RUN: Confirm us-west-2 ElastiCache accepts writes cleanly after promotion."),
        ]
        return ScenarioReport("T14", "ElastiCache Global Datastore Failover", env, "DRY-RUN (pass --confirm to mutate)", started, dt.datetime.now(dt.timezone.utc), steps, metrics={"QuoteErrorsDuringPromotion": 0})

    if backend is None:
        raise RuntimeError("Live AWS backend requires deployed Phase 4 streaming stack.")

    steps: list[ScenarioStep] = []
    fo = backend.trigger_cache_failover("us-west-2")
    steps.append(ScenarioStep("Initiate Cache Promotion", fo.get("status") in {"promoting", "done"}, float(fo.get("durationSeconds", 0.0)), f"status={fo.get('status')}"))

    probe = backend.probe_quotes_during_promotion(samples)
    errs = int(probe.get("errors", 0))
    steps.append(ScenarioStep("Seamless Aurora Fallback During Promotion", errs == 0 and int(probe.get("succeeded", 0)) == samples, float(probe.get("durationSeconds", 0.0)), f"succeeded={probe.get('succeeded')}/{samples} auroraFallbacks={probe.get('auroraFallbacks')} errors={errs}"))

    promoted = backend.verify_cache_primary_region("us-west-2")
    steps.append(ScenarioStep("Verify Standby Cache Writable", promoted, 1.0, f"us_west_2_primary={promoted}"))

    return ScenarioReport(
        test_id="T14",
        title="ElastiCache Global Datastore Failover",
        env=env,
        mode="EXECUTE (--confirm)",
        started_at=started,
        finished_at=dt.datetime.now(dt.timezone.utc),
        steps=steps,
        metrics={"QuoteErrorsDuringPromotion": errs, "PromotedToStandby": promoted},
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_base_parser("T14: ElastiCache failover -> seamless Aurora fallback until promotion completes.")
    parser.add_argument("--samples", type=int, default=30)
    ns = parser.parse_args(argv)
    return emit_and_exit(run_t14(ns.env, samples=ns.samples, confirm=ns.confirm), ns.report_path)


if __name__ == "__main__":
    raise SystemExit(main())
