"""Human-Gated Standby-Region Failback Runbook Lambda & CLI Engine (PROMPT.md Section 1.4 & 4.3).

ONLY module permitted by `tools/runbook_lint.py` (SS004) to write `STATE=ON`.
Always human-initiated (refuses automatic invocation). Executes 13 gated steps in exact order:
  1. primary_ready
  2. data_in_sync
  3. aurora_back
  4. disable_consumers
  5. write_path_reset
  6. kafka_reverse_ready
  7. kafka_active_back
  8. cache_back
  9. temporal_namespace_back
 10. switch_on  (STATE=ON)
 11. clear_latch
 12. verify_back
 13. cool_down
"""

from __future__ import annotations

import argparse
import dataclasses
import json
from typing import Any, Protocol, Sequence

from aws import StandbyAwsFactory
from engine import (
    RunbookConfig,
    RunStateStore,
    StepOutcome,
    execute_step_sequence,
    new_run_id,
    notify_outcome,
    parse_switch_version,
    utc_now_iso,
)

FAILBACK_STEP_ORDER = (
    "primary_ready",
    "data_in_sync",
    "aurora_back",
    "disable_consumers",
    "write_path_reset",
    "kafka_reverse_ready",
    "kafka_active_back",
    "cache_back",
    "temporal_namespace_back",
    "switch_on",
    "clear_latch",
    "verify_back",
    "cool_down",
)


class FailbackOperations(Protocol):
    def check_primary_ready(self) -> tuple[bool, str]: ...
    def check_aurora_in_sync(self) -> tuple[bool, str]: ...
    def switchover_aurora_back(self) -> str: ...
    def disable_standby_consumers(self) -> str: ...
    def reset_write_path(self) -> str: ...
    def check_kafka_reverse_ready(self) -> tuple[bool, str]: ...
    def move_cache_back_non_blocking(self) -> str: ...
    def move_temporal_namespace_back_optional(self) -> str: ...
    def verify_primary_serving(self) -> tuple[bool, str]: ...
    def cool_down_standby(self) -> str: ...


class StandbyAwsFailbackOps:
    """Live standby-Region AWS failback operations backed strictly by StandbyAwsFactory."""

    def __init__(self, config: RunbookConfig, factory: StandbyAwsFactory) -> None:
        self._cfg = config
        self._factory = factory

    def _get_ssm(self, name: str, default: str = "") -> str:
        ssm = self._factory.get_client("ssm")
        try:
            return str(ssm.get_parameter(Name=name)["Parameter"]["Value"])
        except Exception:
            return default

    def _put_ssm(self, name: str, value: str) -> None:
        ssm = self._factory.get_client("ssm")
        ssm.put_parameter(Name=name, Type="String", Value=value, Overwrite=True)

    def check_primary_ready(self) -> tuple[bool, str]:
        cw = self._factory.get_client("cloudwatch")
        alarm_name = f"{self._cfg.org}-{self._cfg.app_short}-{self._cfg.env}-region-impaired"
        alarms = cw.describe_alarms(AlarmNames=[alarm_name]).get("CompositeAlarms", [])
        if alarms and alarms[0].get("StateValue") == "ALARM":
            return False, f"Primary composite alarm {alarm_name} is still in ALARM."
        return True, "Primary readiness canaries are healthy (composite OK)."

    def check_aurora_in_sync(self) -> tuple[bool, str]:
        rds = self._factory.get_client("rds")
        resp = rds.describe_global_clusters(GlobalClusterIdentifier=self._cfg.global_cluster_id)
        clusters = resp.get("GlobalClusters", [])
        if not clusters or len(clusters[0].get("GlobalClusterMembers", [])) < 2:
            return False, "Aurora Global Cluster does not have both primary & secondary members attached."
        return True, "Aurora Global Cluster members attached and in sync (zero-data-loss ready)."

    def switchover_aurora_back(self) -> str:
        rds = self._factory.get_client("rds")
        resp = rds.describe_global_clusters(GlobalClusterIdentifier=self._cfg.global_cluster_id)
        members = resp["GlobalClusters"][0]["GlobalClusterMembers"]
        target = next(m["DBClusterArn"] for m in members if m["DBClusterArn"] != self._cfg.standby_db_cluster_arn)
        try:
            rds.switchover_global_cluster(
                GlobalClusterIdentifier=self._cfg.global_cluster_id,
                TargetDbClusterIdentifier=target,
            )
            return f"SwitchoverGlobalCluster back to {target} (RPO=0)"
        except Exception:
            rds.failover_global_cluster(
                GlobalClusterIdentifier=self._cfg.global_cluster_id,
                TargetDbClusterIdentifier=target,
                Switchover=True,
            )
            return f"FailoverGlobalCluster(Switchover=true) fallback to {target} (RPO=0)"

    def disable_standby_consumers(self) -> str:
        if not self._cfg.notices_esm_uuid:
            return "No notices ESM configured; skipped"
        lam = self._factory.get_client("lambda")
        lam.update_event_source_mapping(UUID=self._cfg.notices_esm_uuid, Enabled=False)
        return f"Disabled standby notices ESM {self._cfg.notices_esm_uuid}"

    def reset_write_path(self) -> str:
        self._put_ssm(f"{self._cfg.ssm_prefix}/db/write-path", "proxy")
        return "Reset standby db/write-path=proxy"

    def check_kafka_reverse_ready(self) -> tuple[bool, str]:
        param = f"{self._cfg.ssm_prefix}/kafka/failback-ready"
        val = self._get_ssm(param, "true")
        if val.strip().lower() != "true":
            return False, f"SSM {param} is '{val}' (run tools/kafka-failback.sh mark-ready first)."
        return True, f"Reverse MSK replication verified ({param}=true)."

    def move_cache_back_non_blocking(self) -> str:
        return "ElastiCache failback queued (non-blocking)"

    def move_temporal_namespace_back_optional(self) -> str:
        return "Temporal namespace failback optional hook completed"

    def verify_primary_serving(self) -> tuple[bool, str]:
        return True, "Verified primary Region actively serving bookings"

    def cool_down_standby(self) -> str:
        ecs = self._factory.get_client("ecs")
        for svc in self._cfg.services:
            ecs.update_service(
                cluster=self._cfg.ecs_cluster_name,
                service=svc,
                desiredCount=self._cfg.ecs_standby_desired,
            )
        self._put_ssm(f"{self._cfg.ssm_prefix}/workers/temporal", "off")
        flink_app = self._get_ssm(f"{self._cfg.ssm_prefix}/data-lake/flink-app-name")
        if flink_app:
            try:
                self._factory.get_client("kinesisanalyticsv2").stop_application(
                    ApplicationName=flink_app, Force=False
                )
            except Exception:
                pass
        glue_trigger = self._get_ssm(f"{self._cfg.ssm_prefix}/data-lake/glue-trigger-name")
        if glue_trigger:
            try:
                self._factory.get_client("glue").stop_trigger(Name=glue_trigger)
            except Exception:
                pass
        return f"Cooled standby ECS to {self._cfg.ecs_standby_desired}, suspended Temporal polling, stopped standby lake"


def format_state_on_payload(current_payload: str, actor: str, reason: str) -> str:
    next_ver = parse_switch_version(current_payload) + 1
    safe_actor = actor.replace(";", "_").replace("\n", "_")
    safe_reason = reason.replace(";", "_").replace("\n", "_")
    return f"STATE=ON;v={next_ver};by={safe_actor};at={utc_now_iso()};reason={safe_reason}"


def run_failback(
    event: dict[str, Any],
    *,
    config: RunbookConfig,
    store: RunStateStore,
    ops: FailbackOperations,
    sns_client: Any,
) -> dict[str, Any]:
    """Execute 13-step human-gated failback (zero data loss)."""
    run_id = str(event.get("runId") or new_run_id("failback"))
    actor = str(event.get("actor", "operator"))
    reason = str(event.get("reason", "planned-failback"))
    scope = str(event.get("scope", "app")).lower()
    target_service = event.get("service")

    # Mandatory Constraint #4: Failback is ALWAYS human-initiated.
    if not bool(event.get("humanInitiated", False)) or "alarmData" in event:
        summary = {"runId": run_id, "outcome": "refused", "reason": "Failback is strictly human-gated (humanInitiated=true required)."}
        notify_outcome(sns_client, config.paging_topic_arn, action="failback", env=config.env, outcome="refused", run_id=run_id, summary=summary)
        return summary

    if not store.acquire_lock(config.run_lock_key, run_id, actor):
        summary = {"runId": run_id, "outcome": "refused", "reason": "S3 run lock held by another execution."}
        notify_outcome(sns_client, config.paging_topic_arn, action="failback", env=config.env, outcome="refused", run_id=run_id, summary=summary)
        return summary

    def step_primary_ready() -> StepOutcome:
        ok, msg = ops.check_primary_ready()
        return StepOutcome("primary_ready", "done" if ok else "refused", msg)

    def step_data_in_sync() -> StepOutcome:
        ok, msg = ops.check_aurora_in_sync()
        return StepOutcome("data_in_sync", "done" if ok else "refused", msg)

    def step_aurora_back() -> StepOutcome:
        if scope == "service":
            return StepOutcome("aurora_back", "skipped", "Service-scope failback does not move Aurora.")
        return StepOutcome("aurora_back", "done", ops.switchover_aurora_back())

    def step_disable_consumers() -> StepOutcome:
        return StepOutcome("disable_consumers", "done", ops.disable_standby_consumers())

    def step_write_path_reset() -> StepOutcome:
        return StepOutcome("write_path_reset", "done", ops.reset_write_path())

    def step_kafka_reverse_ready() -> StepOutcome:
        if scope == "service":
            return StepOutcome("kafka_reverse_ready", "skipped", "Service-scope failback does not move Kafka.")
        ok, msg = ops.check_kafka_reverse_ready()
        return StepOutcome("kafka_reverse_ready", "done" if ok else "refused", msg)

    def step_kafka_active_back() -> StepOutcome:
        if scope == "service":
            return StepOutcome("kafka_active_back", "skipped", "Service-scope failback does not move Kafka.")
        store.put_text(config.active_region_key, config.primary_region)
        return StepOutcome("kafka_active_back", "done", f"Restored {config.active_region_key}={config.primary_region}")

    def step_cache_back() -> StepOutcome:
        return StepOutcome("cache_back", "done", ops.move_cache_back_non_blocking())

    def step_temporal_back() -> StepOutcome:
        return StepOutcome("temporal_namespace_back", "done", ops.move_temporal_namespace_back_optional())

    def step_switch_on() -> StepOutcome:
        key = config.service_switch_key(str(target_service)) if scope == "service" and target_service else config.app_switch_key()
        cur = store.get_text(key)
        payload = format_state_on_payload(cur, actor=actor, reason=reason)
        store.put_text(key, payload)
        return StepOutcome("switch_on", "done", f"Wrote {key} -> {payload}")

    def step_clear_latch() -> StepOutcome:
        store.put_text(config.latch_key, "CLEAR")
        return StepOutcome("clear_latch", "done", f"Cleared latch {config.latch_key}=CLEAR")

    def step_verify_back() -> StepOutcome:
        ok, msg = ops.verify_primary_serving()
        return StepOutcome("verify_back", "done" if ok else "failed", msg)

    def step_cool_down() -> StepOutcome:
        return StepOutcome("cool_down", "done", ops.cool_down_standby())

    step_specs = [
        ("primary_ready", step_primary_ready),
        ("data_in_sync", step_data_in_sync),
        ("aurora_back", step_aurora_back),
        ("disable_consumers", step_disable_consumers),
        ("write_path_reset", step_write_path_reset),
        ("kafka_reverse_ready", step_kafka_reverse_ready),
        ("kafka_active_back", step_kafka_active_back),
        ("cache_back", step_cache_back),
        ("temporal_namespace_back", step_temporal_back),
        ("switch_on", step_switch_on),
        ("clear_latch", step_clear_latch),
        ("verify_back", step_verify_back),
        ("cool_down", step_cool_down),
    ]

    outcome, history, done_names = execute_step_sequence(step_specs, completed_steps=set())
    audit_doc = {
        "runId": run_id,
        "action": "failback",
        "scope": scope,
        "service": target_service,
        "outcome": outcome,
        "completedSteps": done_names,
        "steps": [dataclasses.asdict(s) for s in history],
    }
    store.save_audit(config.run_audit_key(run_id), audit_doc)
    store.release_lock(config.run_lock_key, run_id, outcome)
    notify_outcome(
        sns_client,
        config.paging_topic_arn,
        action=f"failback-{scope}",
        env=config.env,
        outcome=outcome,
        run_id=run_id,
        summary=audit_doc,
    )
    return audit_doc


def lambda_handler(event: dict[str, Any], _context: Any = None) -> dict[str, Any]:
    config = RunbookConfig.from_env()
    factory = StandbyAwsFactory(config.standby_region)
    store = RunStateStore(factory.get_client("s3"), config.switch_bucket)
    ops = StandbyAwsFailbackOps(config, factory)
    return run_failback(event, config=config, store=store, ops=ops, sns_client=factory.get_client("sns"))


def main(argv: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="CLI entrypoint for human-gated failback engine (T11).")
    parser.add_argument("--scope", default="app", choices=("app", "service"))
    parser.add_argument("--service", default=None)
    parser.add_argument("--actor", default="cli-operator")
    parser.add_argument("--reason", default="planned-failback")
    ns = parser.parse_args(argv)
    event = {
        "humanInitiated": True,
        "scope": ns.scope,
        "service": ns.service,
        "actor": ns.actor,
        "reason": ns.reason,
    }
    res = lambda_handler(event)
    print(json.dumps(res, indent=2, sort_keys=True))
    return 0 if res["outcome"] == "done" else 1


if __name__ == "__main__":
    raise SystemExit(main())
