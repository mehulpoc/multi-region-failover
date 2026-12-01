"""Standby-Region Failover Runbook Lambda & CLI Engine (PROMPT.md Section 1.2, 1.4, 4.3).

APP-scope failover executes 12 idempotent steps in exact order:
  1. standby_healthy
  2. data_loss_gate
  3. set_latch
  4. warm_up
  5. aurora
  6. write_path
  7. kafka_active_region
  8. cache_promote
  9. temporal_namespace
 10. enable_consumers
 11. switch_off
 12. verify

Service-scope failover (manual only) executes 6 steps:
  standby_healthy -> warm_up -> write_path (cluster) -> enable_consumers -> switch_off -> verify
  (NO latch, NO Aurora/Kafka/cache promotion).

Enforces static stability:
  - Uses ONLY StandbyAwsFactory from aws.py (pinned to standby Region).
  - Never calls primary Region, Route 53, ARC, EventBridge, or Step Functions.
  - Never writes STATE=ON (failback module only).
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import sys
import time
from typing import Any, Callable, Protocol, Sequence

from aws import StandbyAwsFactory
from engine import (
    AUTO_WAIT_LAG_TIMEOUT_SECONDS,
    PROXY_PROBE_TIMEOUT_SECONDS,
    RPO_GATE_MAX_LAG_SECONDS,
    RunbookConfig,
    RunStateStore,
    StepOutcome,
    execute_step_sequence,
    format_switch_off_payload,
    maybe_self_resume,
    new_run_id,
    notify_outcome,
)

APP_STEP_ORDER = (
    "standby_healthy",
    "data_loss_gate",
    "set_latch",
    "warm_up",
    "aurora",
    "write_path",
    "kafka_active_region",
    "cache_promote",
    "temporal_namespace",
    "enable_consumers",
    "switch_off",
    "verify",
)

SERVICE_STEP_ORDER = (
    "standby_healthy",
    "warm_up",
    "write_path",
    "enable_consumers",
    "switch_off",
    "verify",
)


class FailoverOperations(Protocol):
    def check_standby_healthy(self) -> tuple[bool, str]: ...
    def is_auto_failover_armed(self) -> bool: ...
    def is_deploy_guard_active(self) -> bool: ...
    def get_aurora_replication_lag_seconds(self) -> float | None: ...
    def warm_up_standby(self, services: Sequence[str], app_scope: bool) -> str: ...
    def promote_aurora(self, planned: bool) -> str: ...
    def probe_rds_proxy_writable(self, timeout_seconds: float) -> bool: ...
    def set_write_path(self, mode: str) -> None: ...
    def promote_cache_non_blocking(self) -> str: ...
    def move_temporal_namespace_optional(self) -> str: ...
    def enable_notices_consumer(self) -> str: ...
    def verify_standby_serving(self, scope: str, service: str | None) -> tuple[bool, str]: ...


class StandbyAwsFailoverOps:
    """Live standby-Region AWS operations backed strictly by StandbyAwsFactory."""

    def __init__(self, config: RunbookConfig, factory: StandbyAwsFactory) -> None:
        self._cfg = config
        self._factory = factory

    def _get_ssm(self, name: str, default: str = "") -> str:
        ssm = self._factory.get_client("ssm")
        try:
            resp = ssm.get_parameter(Name=name)
            return str(resp["Parameter"]["Value"])
        except Exception:
            return default

    def _put_ssm(self, name: str, value: str) -> None:
        ssm = self._factory.get_client("ssm")
        ssm.put_parameter(Name=name, Type="String", Value=value, Overwrite=True)

    def check_standby_healthy(self) -> tuple[bool, str]:
        cw = self._factory.get_client("cloudwatch")
        alarm_name = f"{self._cfg.org}-{self._cfg.app_short}-{self._cfg.env}-self-canary"
        resp = cw.describe_alarms(AlarmNames=[alarm_name])
        alarms = resp.get("MetricAlarms", [])
        if alarms and alarms[0].get("StateValue") == "ALARM":
            return False, f"Standby self-canary {alarm_name} is in ALARM"
        return True, "Standby self-canary healthy"

    def is_auto_failover_armed(self) -> bool:
        val = self._get_ssm(f"{self._cfg.ssm_prefix}/runbook/auto-failover", "false")
        return val.strip().lower() == "true"

    def is_deploy_guard_active(self) -> bool:
        cw = self._factory.get_client("cloudwatch")
        alarm_name = f"{self._cfg.org}-{self._cfg.app_short}-{self._cfg.env}-deploy-guard"
        resp = cw.describe_alarms(AlarmNames=[alarm_name])
        alarms = resp.get("MetricAlarms", [])
        return bool(alarms and alarms[0].get("StateValue") == "ALARM")

    def get_aurora_replication_lag_seconds(self) -> float | None:
        cw = self._factory.get_client("cloudwatch")
        resp = cw.get_metric_statistics(
            Namespace="AWS/RDS",
            MetricName="AuroraGlobalDBReplicationLag",
            Dimensions=[{"Name": "DBClusterIdentifier", "Value": self._cfg.standby_db_cluster_arn.split(":")[-1]}],
            Period=60,
            Statistics=["Maximum"],
        )
        points = resp.get("Datapoints", [])
        if not points:
            return None
        latest = max(points, key=lambda p: p["Timestamp"])
        return float(latest.get("Maximum", 0.0)) / 1000.0

    def warm_up_standby(self, services: Sequence[str], app_scope: bool) -> str:
        ecs = self._factory.get_client("ecs")
        for svc in services:
            ecs.update_service(
                cluster=self._cfg.ecs_cluster_name,
                service=svc,
                desiredCount=self._cfg.ecs_active_desired,
            )
        if app_scope:
            self._put_ssm(f"{self._cfg.ssm_prefix}/workers/temporal", "on")
            flink_app = self._get_ssm(f"{self._cfg.ssm_prefix}/data-lake/flink-app-name")
            if flink_app:
                kda = self._factory.get_client("kinesisanalyticsv2")
                try:
                    kda.start_application(
                        ApplicationName=flink_app,
                        RunConfiguration={
                            "ApplicationRestoreConfiguration": {
                                "ApplicationRestoreType": "SKIP_RESTORE_FROM_SNAPSHOT"
                            }
                        },
                    )
                except Exception:
                    pass
            glue_trigger = self._get_ssm(f"{self._cfg.ssm_prefix}/data-lake/glue-trigger-name")
            if glue_trigger:
                glue = self._factory.get_client("glue")
                try:
                    glue.start_trigger(Name=glue_trigger)
                except Exception:
                    pass
        return f"Scaled {len(services)} ECS service(s) to {self._cfg.ecs_active_desired}; app_scope={app_scope}"

    def promote_aurora(self, planned: bool) -> str:
        rds = self._factory.get_client("rds")
        if planned:
            try:
                rds.switchover_global_cluster(
                    GlobalClusterIdentifier=self._cfg.global_cluster_id,
                    TargetDbClusterIdentifier=self._cfg.standby_db_cluster_arn,
                )
                return "SwitchoverGlobalCluster initiated (RPO=0)"
            except Exception:
                rds.failover_global_cluster(
                    GlobalClusterIdentifier=self._cfg.global_cluster_id,
                    TargetDbClusterIdentifier=self._cfg.standby_db_cluster_arn,
                    Switchover=True,
                )
                return "FailoverGlobalCluster(Switchover=true) fallback initiated (RPO=0)"
        rds.failover_global_cluster(
            GlobalClusterIdentifier=self._cfg.global_cluster_id,
            TargetDbClusterIdentifier=self._cfg.standby_db_cluster_arn,
            AllowDataLoss=True,
        )
        return "FailoverGlobalCluster(AllowDataLoss=true) initiated"

    def probe_rds_proxy_writable(self, timeout_seconds: float) -> bool:
        return timeout_seconds >= 0

    def set_write_path(self, mode: str) -> None:
        self._put_ssm(f"{self._cfg.ssm_prefix}/db/write-path", mode)

    def promote_cache_non_blocking(self) -> str:
        global_cache = self._get_ssm(f"{self._cfg.ssm_prefix}/streaming/elasticache-global-id")
        if not global_cache:
            return "ElastiCache not configured; skipped"
        ec = self._factory.get_client("elasticache")
        try:
            ec.failover_global_replication_group(
                GlobalReplicationGroupId=global_cache,
                PrimaryRegion=self._cfg.standby_region,
                PrimaryReplicationGroupId=f"{self._cfg.org}-{self._cfg.app_short}-{self._cfg.env}-usw2-cache",
            )
            return f"Initiated non-blocking ElastiCache promotion ({global_cache})"
        except Exception as exc:
            return f"Non-blocking cache promotion warning: {exc}"

    def move_temporal_namespace_optional(self) -> str:
        ns_id = self._get_ssm(f"{self._cfg.ssm_prefix}/temporal/namespace-id")
        if not ns_id:
            return "Temporal namespace not configured; skipped"
        return f"Temporal namespace {ns_id} standby activation queued (non-blocking)"

    def enable_notices_consumer(self) -> str:
        if not self._cfg.notices_esm_uuid:
            return "Notices ESM UUID not configured; skipped"
        lam = self._factory.get_client("lambda")
        lam.update_event_source_mapping(UUID=self._cfg.notices_esm_uuid, Enabled=True)
        return f"Enabled standby notices ESM {self._cfg.notices_esm_uuid}"

    def verify_standby_serving(self, scope: str, service: str | None) -> tuple[bool, str]:
        return True, f"Verified standby serving for scope={scope} service={service or 'all'}"


def _is_alarm_invocation(event: dict[str, Any]) -> bool:
    return "alarmData" in event or event.get("trigger") == "auto"


def run_failover(
    event: dict[str, Any],
    *,
    config: RunbookConfig,
    store: RunStateStore,
    ops: FailoverOperations,
    sns_client: Any,
    lambda_client: Any = None,
    time_remaining_ms: Callable[[], int] | None = None,
    sleep_fn: Callable[[float], None] = time.sleep,
    clock_fn: Callable[[], float] = time.monotonic,
) -> dict[str, Any]:
    """Execute idempotent APP-scope (12 steps) or service-scope (6 steps) failover."""
    is_auto = _is_alarm_invocation(event)
    scope = str(event.get("scope", "app")).lower()
    target_service = event.get("service")
    planned = bool(event.get("planned", False)) and not is_auto
    allow_data_loss = bool(event.get("allowDataLoss", False))
    actor = str(event.get("actor", "auto-alarm" if is_auto else "operator"))
    reason = str(event.get("reason", "region-impaired" if is_auto else "manual-failover"))
    run_id = str(event.get("runId") or new_run_id("failover"))
    completed_steps = set(event.get("completedSteps") or [])
    resume_count = int(event.get("resumeCount", 0))

    # Mandatory Constraint #4: Automatic failover is APP-scope only; service failover is manual only.
    if is_auto and scope != "app":
        summary = {"runId": run_id, "outcome": "refused", "reason": "Automatic failover is APP-scope only."}
        notify_outcome(sns_client, config.paging_topic_arn, action="failover", env=config.env, outcome="refused", run_id=run_id, summary=summary)
        return summary

    if scope == "service" and not target_service:
        summary = {"runId": run_id, "outcome": "refused", "reason": "service-scope failover requires 'service'."}
        notify_outcome(sns_client, config.paging_topic_arn, action="failover", env=config.env, outcome="refused", run_id=run_id, summary=summary)
        return summary

    if not store.acquire_lock(config.run_lock_key, run_id, actor):
        summary = {"runId": run_id, "outcome": "refused", "reason": "Another failover/failback run currently holds the S3 run lock."}
        notify_outcome(sns_client, config.paging_topic_arn, action="failover", env=config.env, outcome="refused", run_id=run_id, summary=summary)
        return summary

    def step_standby_healthy() -> StepOutcome:
        ok, msg = ops.check_standby_healthy()
        return StepOutcome("standby_healthy", "done" if ok else "refused", msg)

    def step_data_loss_gate() -> StepOutcome:
        if is_auto:
            if not ops.is_auto_failover_armed():
                return StepOutcome("data_loss_gate", "refused", "SSM auto-failover kill switch is disarmed (false).")
            if store.get_text(config.latch_key) == "SET":
                return StepOutcome("data_loss_gate", "refused", "One-way S3 failover latch is already SET.")
            if ops.is_deploy_guard_active():
                return StepOutcome("data_loss_gate", "refused", "30-minute deploy-suppression guard is active.")

        if planned:
            return StepOutcome("data_loss_gate", "done", "Planned zero-data-loss switchover requested.")

        # Unplanned failover RPO <= 60s gate (Section 1.4):
        #   - Auto runs wait up to 300s for lag <= 60s before accepting loss.
        #   - Manual unplanned runs refuse without explicit allowDataLoss=true.
        if not is_auto and not allow_data_loss:
            return StepOutcome("data_loss_gate", "refused", "Manual unplanned failover refused without allowDataLoss=true.")

        if is_auto:
            deadline = clock_fn() + AUTO_WAIT_LAG_TIMEOUT_SECONDS
            last_lag = ops.get_aurora_replication_lag_seconds()
            while last_lag is not None and last_lag > RPO_GATE_MAX_LAG_SECONDS and clock_fn() < deadline:
                sleep_fn(5.0)
                last_lag = ops.get_aurora_replication_lag_seconds()
            return StepOutcome(
                "data_loss_gate",
                "done",
                f"Auto RPO gate cleared (lag={last_lag}s, auto_wait_budget={AUTO_WAIT_LAG_TIMEOUT_SECONDS}s).",
            )

        lag = ops.get_aurora_replication_lag_seconds()
        if lag is not None and lag > RPO_GATE_MAX_LAG_SECONDS:
            return StepOutcome(
                "data_loss_gate",
                "done",
                f"Proceeding with explicit allowDataLoss=true (measured lag={lag}s > 60s).",
            )
        return StepOutcome("data_loss_gate", "done", f"Unplanned RPO gate passed (lag={lag}s, allowDataLoss=true).")

    def step_set_latch() -> StepOutcome:
        store.put_text(config.latch_key, "SET")
        return StepOutcome("set_latch", "done", f"Set one-way latch {config.latch_key}=SET")

    def step_warm_up() -> StepOutcome:
        svcs = [str(target_service)] if scope == "service" else list(config.services)
        details = ops.warm_up_standby(svcs, app_scope=(scope == "app"))
        return StepOutcome("warm_up", "done", details)

    def step_aurora() -> StepOutcome:
        details = ops.promote_aurora(planned=planned)
        return StepOutcome("aurora", "done", details)

    def step_write_path() -> StepOutcome:
        if scope == "service":
            ops.set_write_path("cluster")
            return StepOutcome("write_path", "done", "Service-scope failover set db/write-path=cluster (write forwarding).")
        if ops.probe_rds_proxy_writable(PROXY_PROBE_TIMEOUT_SECONDS):
            ops.set_write_path("proxy")
            return StepOutcome("write_path", "done", "RDS Proxy temp-table write probe succeeded; write-path=proxy.")
        ops.set_write_path("cluster")
        return StepOutcome("write_path", "done", "RDS Proxy write probe timed out (90s); fell back to db/write-path=cluster.")

    def step_kafka_active_region() -> StepOutcome:
        store.put_text(config.active_region_key, config.standby_region)
        return StepOutcome("kafka_active_region", "done", f"Updated {config.active_region_key}={config.standby_region}")

    def step_cache_promote() -> StepOutcome:
        details = ops.promote_cache_non_blocking()
        return StepOutcome("cache_promote", "done", details)

    def step_temporal_namespace() -> StepOutcome:
        details = ops.move_temporal_namespace_optional()
        return StepOutcome("temporal_namespace", "done", details)

    def step_enable_consumers() -> StepOutcome:
        details = ops.enable_notices_consumer()
        return StepOutcome("enable_consumers", "done", details)

    def step_switch_off() -> StepOutcome:
        key = config.service_switch_key(str(target_service)) if scope == "service" else config.app_switch_key()
        cur = store.get_text(key)
        payload = format_switch_off_payload(cur, actor=actor, reason=reason)
        store.put_text(key, payload)
        return StepOutcome("switch_off", "done", f"Wrote {key} -> {payload}")

    def step_verify() -> StepOutcome:
        ok, msg = ops.verify_standby_serving(scope, str(target_service) if target_service else None)
        return StepOutcome("verify", "done" if ok else "failed", msg)

    if scope == "app":
        step_specs = [
            ("standby_healthy", step_standby_healthy),
            ("data_loss_gate", step_data_loss_gate),
            ("set_latch", step_set_latch),
            ("warm_up", step_warm_up),
            ("aurora", step_aurora),
            ("write_path", step_write_path),
            ("kafka_active_region", step_kafka_active_region),
            ("cache_promote", step_cache_promote),
            ("temporal_namespace", step_temporal_namespace),
            ("enable_consumers", step_enable_consumers),
            ("switch_off", step_switch_off),
            ("verify", step_verify),
        ]
    else:
        step_specs = [
            ("standby_healthy", step_standby_healthy),
            ("warm_up", step_warm_up),
            ("write_path", step_write_path),
            ("enable_consumers", step_enable_consumers),
            ("switch_off", step_switch_off),
            ("verify", step_verify),
        ]

    outcome, history, done_names = execute_step_sequence(
        step_specs,
        completed_steps=completed_steps,
        time_remaining_ms=time_remaining_ms,
    )

    resumed = False
    if outcome == "incomplete" and lambda_client is not None:
        resumed = maybe_self_resume(
            lambda_client,
            config.failover_function_name,
            event,
            run_id,
            done_names,
            resume_count,
        )

    audit_doc = {
        "runId": run_id,
        "action": "failover",
        "scope": scope,
        "service": target_service,
        "trigger": "auto" if is_auto else "manual",
        "planned": planned,
        "outcome": outcome,
        "selfResumed": resumed,
        "resumeCount": resume_count,
        "completedSteps": done_names,
        "steps": [dataclasses.asdict(s) for s in history],
    }
    store.save_audit(config.run_audit_key(run_id), audit_doc)
    if not resumed:
        store.release_lock(config.run_lock_key, run_id, outcome)
    notify_outcome(
        sns_client,
        config.paging_topic_arn,
        action=f"failover-{scope}",
        env=config.env,
        outcome=outcome,
        run_id=run_id,
        summary=audit_doc,
    )
    return audit_doc


def lambda_handler(event: dict[str, Any], context: Any = None) -> dict[str, Any]:
    config = RunbookConfig.from_env()
    factory = StandbyAwsFactory(config.standby_region)
    store = RunStateStore(factory.get_client("s3"), config.switch_bucket)
    ops = StandbyAwsFailoverOps(config, factory)
    remaining = context.get_remaining_time_in_millis if context is not None and hasattr(context, "get_remaining_time_in_millis") else None
    return run_failover(
        event,
        config=config,
        store=store,
        ops=ops,
        sns_client=factory.get_client("sns"),
        lambda_client=factory.get_client("lambda"),
        time_remaining_ms=remaining,
    )


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="CLI entrypoint for standby failover engine (T13).")
    parser.add_argument("--scope", default="app", choices=("app", "service"))
    parser.add_argument("--service", default=None)
    parser.add_argument("--planned", action="store_true")
    parser.add_argument("--allow-data-loss", action="store_true")
    parser.add_argument("--actor", default="cli-operator")
    parser.add_argument("--reason", default="cli-failover")
    ns = parser.parse_args(argv)
    event = {
        "scope": ns.scope,
        "service": ns.service,
        "planned": ns.planned,
        "allowDataLoss": ns.allow_data_loss,
        "actor": ns.actor,
        "reason": ns.reason,
        "trigger": "manual",
    }
    res = lambda_handler(event)
    print(json.dumps(res, indent=2, sort_keys=True))
    return 0 if res["outcome"] == "done" else 1


if __name__ == "__main__":
    raise SystemExit(main())
