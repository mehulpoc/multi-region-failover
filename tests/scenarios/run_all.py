#!/usr/bin/env python3
"""Unified Multi-Region Resiliency Verification Suite Runner (Phase 2 + T1-T19 + TP5).

Dry-run by default; requires `--confirm` for live mutations. Generates a consolidated
Markdown evidence report in `reports/`.
"""

from __future__ import annotations

import argparse
import datetime as dt
import sys
from pathlib import Path
from typing import Callable, Sequence

SCENARIOS_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCENARIOS_DIR.parents[1]
sys.path.insert(0, str(SCENARIOS_DIR))

import phase2_switch_flip as phase2  # noqa: E402
import t1_broken_release as t1  # noqa: E402
import t2_service_failover as t2  # noqa: E402
import t3_planned_switchover as t3  # noqa: E402
import t4_unplanned_failover as t4  # noqa: E402
import t5_msk_unreachable as t5  # noqa: E402
import t6_lambda_outage as t6  # noqa: E402
import t7_bedrock_fault as t7  # noqa: E402
import t8_agentcore_vpce_cut as t8  # noqa: E402
import t9_t10_auto_fis_drill as t9_t10  # noqa: E402
import t11_failback as t11  # noqa: E402
import t12_switch_guard as t12  # noqa: E402
import t13_cli_failover as t13  # noqa: E402
import t14_cache_failover as t14  # noqa: E402
import t15_chat_booking_switchover as t15  # noqa: E402
import t16_voice_booking_switchover as t16  # noqa: E402
import t17_paid_stripe_switchover as t17  # noqa: E402
import t18_temporal_saga_failover as t18  # noqa: E402
import t19_lake_etl_switchover as t19  # noqa: E402
import tp5_temporal_namespace_failover as tp5  # noqa: E402

SCENARIO_REGISTRY: dict[str, Callable[[str, bool], tuple[str, bool]]] = {
    "phase2": lambda env, confirm: ("Phase 2", phase2.run_phase2(phase2.Phase2Config(env=env, confirm=confirm)).overall_passed),
    "t1": lambda env, confirm: ("T1", t1.run_t1(env, confirm=confirm).overall_passed),
    "t2": lambda env, confirm: ("T2", t2.run_t2(env, confirm=confirm).overall_passed),
    "t3": lambda env, confirm: ("T3", t3.run_t3(env, confirm=confirm).overall_passed),
    "t4": lambda env, confirm: ("T4", t4.run_t4(env, allow_data_loss=confirm, confirm=confirm).overall_passed),
    "t5": lambda env, confirm: ("T5", t5.run_t5(env, confirm=confirm).overall_passed),
    "t6": lambda env, confirm: ("T6", t6.run_t6(env, confirm=confirm).overall_passed),
    "t7": lambda env, confirm: ("T7", t7.run_t7(env, confirm=confirm).overall_passed),
    "t8": lambda env, confirm: ("T8", t8.run_t8(env, confirm=confirm).overall_passed),
    "t9_t10": lambda env, confirm: ("T9+T10", t9_t10.run_t9_t10(env, confirm=confirm).overall_passed),
    "t11": lambda env, confirm: ("T11", t11.run_t11(env, confirm=confirm).overall_passed),
    "t12": lambda env, confirm: ("T12", t12.run_t12(env, confirm=confirm).overall_passed),
    "t13": lambda env, confirm: ("T13", t13.run_t13(env, confirm=confirm).overall_passed),
    "t14": lambda env, confirm: ("T14", t14.run_t14(env, confirm=confirm).overall_passed),
    "t15": lambda env, confirm: ("T15", t15.run_t15(env, confirm=confirm).overall_passed),
    "t16": lambda env, confirm: ("T16", t16.run_t16(env, confirm=confirm).overall_passed),
    "t17": lambda env, confirm: ("T17", t17.run_t17(env, confirm=confirm).overall_passed),
    "t18": lambda env, confirm: ("T18", t18.run_t18(env, confirm=confirm).overall_passed),
    "t19": lambda env, confirm: ("T19", t19.run_t19(env, confirm=confirm).overall_passed),
    "tp5": lambda env, confirm: ("TP5", tp5.run_tp5(env, confirm=confirm).overall_passed),
}


def run_suite(
    env: str,
    *,
    only: Sequence[str] | None = None,
    confirm: bool = False,
) -> tuple[bool, str]:
    keys = list(only) if only else list(SCENARIO_REGISTRY.keys())
    started = dt.datetime.now(dt.timezone.utc)
    results: list[tuple[str, bool]] = []
    for key in keys:
        if key not in SCENARIO_REGISTRY:
            raise ValueError(f"Unknown scenario '{key}'. Available: {', '.join(SCENARIO_REGISTRY)}")
        results.append(SCENARIO_REGISTRY[key](env, confirm))

    all_passed = all(ok for _, ok in results)
    mode = "EXECUTE (--confirm)" if confirm else "DRY-RUN (pass --confirm to mutate)"
    lines = [
        f"# Multi-Region Resiliency Verification Suite Summary ({env})",
        "",
        f"- **Outcome:** `{'PASS' if all_passed else 'FAIL'}`",
        f"- **Mode:** `{mode}`",
        f"- **Timestamp (UTC):** `{started.isoformat()}`",
        f"- **Scenarios Passed:** `{sum(1 for _, ok in results if ok)}/{len(results)}`",
        "",
        "| Scenario | Result |",
        "| --- | --- |",
    ]
    for label, ok in results:
        lines.append(f"| {label} | `{'PASS' if ok else 'FAIL'}` |")
    lines.append("")
    return all_passed, "\n".join(lines)


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run all multi-region resiliency verification scenarios.")
    parser.add_argument("--env", default="dev", choices=("dev", "test", "qa", "stage", "prod"))
    parser.add_argument("--only", nargs="*", help="Subset of scenarios (e.g., phase2 t1 t3).")
    parser.add_argument("--confirm", action="store_true")
    parser.add_argument("--report-path", type=Path, default=None)
    ns = parser.parse_args(argv)

    passed, md = run_suite(ns.env, only=ns.only, confirm=ns.confirm)
    out = ns.report_path or (
        REPO_ROOT / "reports" / f"suite-{ns.env}-{dt.datetime.now(dt.timezone.utc).strftime('%Y%m%d-%H%M%SZ')}.md"
    )
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(md, encoding="utf-8")
    print(md)
    print(f"Consolidated report written to: {out}")
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
