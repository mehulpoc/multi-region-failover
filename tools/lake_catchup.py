#!/usr/bin/env python3
"""Weekly Standby Data Lake Catch-Up Tool (PROMPT.md Section 4.4 & Milestone 4).

Warm-standby Managed Flink (`us-west-2`) stays stopped to minimize idle KPU cost, while
MSK retains `booking.events` for 7 days. Running this script weekly:
  1. Starts standby Flink (`SKIP_RESTORE_FROM_SNAPSHOT`)
  2. Waits until standby consumer group lag drains to 0 (Iceberg v2 upserts deduplicate on event_id)
  3. Stops standby Flink cleanly
  4. Records `last-catchup-utc` in standby SSM for nightly MWAA drill-readiness verification

Dry-run by default; pass `--confirm` to mutate AWS resources.
"""

from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
import os
import time
from typing import Callable, Protocol, Sequence


@dataclasses.dataclass(frozen=True)
class CatchupConfig:
    env: str
    org: str = "acme"
    app_short: str = "app1"
    standby_region: str = "us-west-2"
    flink_app_name: str = ""
    timeout_seconds: int = 900
    poll_interval_seconds: int = 15
    confirm: bool = False

    @property
    def ssm_prefix(self) -> str:
        return f"/{self.org}/{self.app_short}/{self.env}/{self.standby_region}"

    @property
    def resolved_flink_app(self) -> str:
        return self.flink_app_name or f"{self.org}-{self.app_short}-{self.env}-usw2-booking-lake"

    @property
    def freshness_param(self) -> str:
        return f"{self.ssm_prefix}/data-lake/last-catchup-utc"


class LakeCatchupBackend(Protocol):
    def describe_status(self, app_name: str) -> str: ...
    def start_without_snapshot(self, app_name: str) -> None: ...
    def get_kafka_lag(self, app_name: str) -> int: ...
    def stop_app(self, app_name: str) -> None: ...
    def record_freshness(self, param_name: str, iso_ts: str) -> None: ...


class BotoLakeCatchupBackend:
    def __init__(self, standby_region: str) -> None:
        import boto3

        os.environ["AWS_STS_REGIONAL_ENDPOINTS"] = "regional"
        self._kda = boto3.client("kinesisanalyticsv2", region_name=standby_region)
        self._cw = boto3.client("cloudwatch", region_name=standby_region)
        self._ssm = boto3.client("ssm", region_name=standby_region)

    def describe_status(self, app_name: str) -> str:
        resp = self._kda.describe_application(ApplicationName=app_name)
        return str(resp["ApplicationDetail"]["ApplicationStatus"])

    def start_without_snapshot(self, app_name: str) -> None:
        self._kda.start_application(
            ApplicationName=app_name,
            RunConfiguration={
                "ApplicationRestoreConfiguration": {
                    "ApplicationRestoreType": "SKIP_RESTORE_FROM_SNAPSHOT"
                }
            },
        )

    def get_kafka_lag(self, app_name: str) -> int:
        end = dt.datetime.now(dt.timezone.utc)
        start = end - dt.timedelta(minutes=5)
        resp = self._cw.get_metric_statistics(
            Namespace="AWS/KinesisAnalytics",
            MetricName="records_lag_max",
            Dimensions=[{"Name": "Application", "Value": app_name}],
            StartTime=start,
            EndTime=end,
            Period=60,
            Statistics=["Maximum"],
        )
        points = resp.get("Datapoints", [])
        if not points:
            return 0
        latest = max(points, key=lambda p: p["Timestamp"])
        return int(latest.get("Maximum", 0))

    def stop_app(self, app_name: str) -> None:
        self._kda.stop_application(ApplicationName=app_name, Force=False)

    def record_freshness(self, param_name: str, iso_ts: str) -> None:
        self._ssm.put_parameter(Name=param_name, Type="String", Value=iso_ts, Overwrite=True)


def run_catchup(
    config: CatchupConfig,
    *,
    backend: LakeCatchupBackend | None = None,
    sleep_fn: Callable[[float], None] = time.sleep,
    clock_fn: Callable[[], float] = time.monotonic,
) -> dict[str, object]:
    app_name = config.resolved_flink_app
    if not config.confirm:
        return {
            "mode": "DRY-RUN",
            "status": "planned",
            "flinkApp": app_name,
            "region": config.standby_region,
            "freshnessParam": config.freshness_param,
        }

    client = backend or BotoLakeCatchupBackend(config.standby_region)
    initial_status = client.describe_status(app_name)
    started_here = False
    if initial_status != "RUNNING":
        client.start_without_snapshot(app_name)
        started_here = True

    drained = False
    lag = -1
    t0 = clock_fn()
    try:
        while True:
            lag = client.get_kafka_lag(app_name)
            if lag == 0:
                drained = True
                break
            if clock_fn() - t0 >= config.timeout_seconds:
                break
            sleep_fn(config.poll_interval_seconds)
    finally:
        if started_here:
            client.stop_app(app_name)

    freshness_ts = ""
    if drained:
        freshness_ts = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        client.record_freshness(config.freshness_param, freshness_ts)

    return {
        "mode": "EXECUTE",
        "status": "done" if drained else "timeout",
        "flinkApp": app_name,
        "region": config.standby_region,
        "finalLag": lag,
        "stoppedAfterDrain": started_here,
        "freshnessTimestamp": freshness_ts,
    }


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Weekly warm-standby Flink lake catch-up tool.")
    parser.add_argument("--env", default="dev", choices=("dev", "test", "qa", "stage", "prod"))
    parser.add_argument("--org", default="acme")
    parser.add_argument("--app", dest="app_short", default="app1")
    parser.add_argument("--standby-region", default="us-west-2")
    parser.add_argument("--flink-app", dest="flink_app_name", default="")
    parser.add_argument("--timeout", type=int, default=900)
    parser.add_argument("--poll-interval", type=int, default=15)
    parser.add_argument("--confirm", action="store_true")
    ns = parser.parse_args(argv)

    cfg = CatchupConfig(
        env=ns.env,
        org=ns.org,
        app_short=ns.app_short,
        standby_region=ns.standby_region,
        flink_app_name=ns.flink_app_name,
        timeout_seconds=ns.timeout,
        poll_interval_seconds=ns.poll_interval,
        confirm=ns.confirm,
    )
    res = run_catchup(cfg)
    for k, v in res.items():
        print(f"{k}: {v}")
    return 0 if res["status"] in {"planned", "done"} else 1


if __name__ == "__main__":
    raise SystemExit(main())
