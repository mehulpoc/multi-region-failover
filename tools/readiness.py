#!/usr/bin/env python3
"""Read-only Nightly Drill-Readiness Checker (PROMPT.md Section 4.4 & MWAA Airflow DAG).

Runs exclusively in standby Region (`us-west-2`) with strictly READ-ONLY switch permissions
(NEVER writes switches). Checks all 10 readiness pillars:
  1. Primary switches are STATE=ON (ready to flip)
  2. Latch `latch/<app>` is CLEAR
  3. Auto-failover SSM arming flag inspected & reported
  4. Composite alarm (`region-impaired`) is in OK state
  5. Synthetics canaries (`s1`, `s2`, `self`) are RUNNING
  6. Failover Lambda is Active
  7. Aurora Global Cluster has >= 2 members and replication lag <= 60 s
  8. Standby ECS services running at >= standby desired capacity
  9. Deploy-suppression guard is NOT stuck in ALARM
 10. Standby data-lake catch-up freshness is < 7 days (within Kafka retention)

Publishes JSON report to S3 (readiness bucket), emits `DrillReady` metric (1 or 0),
and publishes SNS alert if any check fails.
"""

from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
import json
import os
from typing import Any, Protocol, Sequence


@dataclasses.dataclass(frozen=True)
class ReadinessCheck:
    name: str
    passed: bool
    details: str


@dataclasses.dataclass(frozen=True)
class ReadinessReport:
    env: str
    region: str
    checked_at: str
    checks: list[ReadinessCheck]

    @property
    def ready(self) -> bool:
        return all(c.passed for c in self.checks)

    def to_dict(self) -> dict[str, Any]:
        return {
            "env": self.env,
            "region": self.region,
            "checkedAt": self.checked_at,
            "drillReady": self.ready,
            "passedCount": sum(1 for c in self.checks if c.passed),
            "totalCount": len(self.checks),
            "checks": [dataclasses.asdict(c) for c in self.checks],
        }


class ReadinessBackend(Protocol):
    def get_app_switch_state(self) -> str: ...
    def get_latch_state(self) -> str: ...
    def get_auto_failover_armed(self) -> bool: ...
    def get_composite_alarm_state(self) -> str: ...
    def get_canaries_running(self) -> bool: ...
    def get_failover_lambda_active(self) -> bool: ...
    def get_aurora_status(self) -> tuple[int, float]: ...
    def get_standby_ecs_ready(self) -> bool: ...
    def get_deploy_guard_state(self) -> str: ...
    def get_lake_freshness_age_days(self) -> float | None: ...
    def publish_report_and_metric(self, report: ReadinessReport) -> None: ...
    def send_failure_alert(self, report: ReadinessReport) -> None: ...


def evaluate_readiness(
    env: str,
    region: str,
    backend: ReadinessBackend,
    *,
    max_aurora_lag_seconds: float = 60.0,
    max_lake_age_days: float = 6.5,
) -> ReadinessReport:
    checks: list[ReadinessCheck] = []

    sw = backend.get_app_switch_state()
    checks.append(ReadinessCheck("switches", sw == "ON", f"primary_app_switch={sw}"))

    latch = backend.get_latch_state()
    checks.append(ReadinessCheck("latch", latch == "CLEAR", f"latch={latch}"))

    armed = backend.get_auto_failover_armed()
    checks.append(ReadinessCheck("arming", True, f"auto_failover_armed={armed}"))

    comp = backend.get_composite_alarm_state()
    checks.append(ReadinessCheck("alarms", comp == "OK", f"region_impaired={comp}"))

    canaries_ok = backend.get_canaries_running()
    checks.append(ReadinessCheck("canaries", canaries_ok, f"all_canaries_running={canaries_ok}"))

    lam_ok = backend.get_failover_lambda_active()
    checks.append(ReadinessCheck("runbook_lambda", lam_ok, f"failover_lambda_active={lam_ok}"))

    members, lag_s = backend.get_aurora_status()
    aurora_ok = members >= 2 and lag_s <= max_aurora_lag_seconds
    checks.append(ReadinessCheck("aurora_lag_and_members", aurora_ok, f"members={members} lag_seconds={lag_s:.1f}"))

    ecs_ok = backend.get_standby_ecs_ready()
    checks.append(ReadinessCheck("standby_capacity", ecs_ok, f"standby_ecs_ready={ecs_ok}"))

    dg = backend.get_deploy_guard_state()
    checks.append(ReadinessCheck("deploy_guard", dg != "ALARM", f"deploy_guard={dg}"))

    lake_age = backend.get_lake_freshness_age_days()
    lake_ok = lake_age is None or lake_age <= max_lake_age_days
    checks.append(ReadinessCheck("standby_lake_freshness", lake_ok, f"age_days={lake_age}"))

    report = ReadinessReport(
        env=env,
        region=region,
        checked_at=dt.datetime.now(dt.timezone.utc).isoformat(),
        checks=checks,
    )
    backend.publish_report_and_metric(report)
    if not report.ready:
        backend.send_failure_alert(report)
    return report


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Read-only drill-readiness verifier (us-west-2).")
    parser.add_argument("--env", default=os.environ.get("ENV_NAME", "dev"))
    parser.add_argument("--region", default=os.environ.get("STANDBY_REGION", "us-west-2"))
    parser.add_argument("--dry-run", action="store_true", help="Print readiness checklist without AWS calls.")
    ns = parser.parse_args(argv)

    if ns.dry_run:
        print(
            json.dumps(
                {
                    "mode": "DRY-RUN",
                    "env": ns.env,
                    "region": ns.region,
                    "checks": [
                        "switches",
                        "latch",
                        "arming",
                        "alarms",
                        "canaries",
                        "runbook_lambda",
                        "aurora_lag_and_members",
                        "standby_capacity",
                        "deploy_guard",
                        "standby_lake_freshness",
                    ],
                },
                indent=2,
            )
        )
        return 0

    print("Use MWAA DAG or provide a configured ReadinessBackend with AWS credentials.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
