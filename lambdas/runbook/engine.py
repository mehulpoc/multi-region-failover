"""Shared runbook engine: S3 run lock, step audit trail, self-resume, and SNS paging (Section 4.3)."""

from __future__ import annotations

import dataclasses
import datetime as dt
import json
import os
import re
import uuid
from typing import Any, Callable

VERSION_RE = re.compile(r";v=(\d+)")
MAX_SELF_RESUMES = 5
RPO_GATE_MAX_LAG_SECONDS = 60.0
AUTO_WAIT_LAG_TIMEOUT_SECONDS = 300.0
PROXY_PROBE_TIMEOUT_SECONDS = 90.0


@dataclasses.dataclass(frozen=True)
class RunbookConfig:
    org: str
    app_short: str
    env: str
    primary_region: str
    standby_region: str
    switch_bucket: str
    paging_topic_arn: str
    global_cluster_id: str
    standby_db_cluster_arn: str
    ecs_cluster_name: str
    ecs_active_desired: int
    ecs_standby_desired: int
    notices_esm_uuid: str
    failover_function_name: str = ""
    services: tuple[str, ...] = (
        "svc-api",
        "svc-availability",
        "svc-quote",
        "svc-tax",
        "svc-booking",
        "svc-worker",
    )

    @property
    def ssm_prefix(self) -> str:
        return f"/{self.org}/{self.app_short}/{self.env}/{self.standby_region}"

    @property
    def latch_key(self) -> str:
        return f"latch/{self.app_short}"

    @property
    def active_region_key(self) -> str:
        return f"active-region/{self.app_short}"

    @property
    def run_lock_key(self) -> str:
        return f"runs/{self.app_short}/current.json"

    def app_switch_key(self) -> str:
        return f"switch/{self.app_short}/{self.primary_region}"

    def service_switch_key(self, service: str) -> str:
        return f"switch/{self.app_short}/{service}/{self.primary_region}"

    def run_audit_key(self, run_id: str) -> str:
        return f"runs/{self.app_short}/{run_id}.json"

    @classmethod
    def from_env(cls) -> "RunbookConfig":
        svcs = tuple(
            s.strip()
            for s in os.environ.get(
                "SERVICES",
                "svc-api,svc-availability,svc-quote,svc-tax,svc-booking,svc-worker",
            ).split(",")
            if s.strip()
        )
        return cls(
            org=os.environ.get("ORG", "acme"),
            app_short=os.environ.get("APP_SHORT", "app1"),
            env=os.environ.get("ENV_NAME", "dev"),
            primary_region=os.environ["PRIMARY_REGION"],
            standby_region=os.environ["STANDBY_REGION"],
            switch_bucket=os.environ["SWITCH_BUCKET"],
            paging_topic_arn=os.environ["PAGING_TOPIC_ARN"],
            global_cluster_id=os.environ["GLOBAL_CLUSTER_ID"],
            standby_db_cluster_arn=os.environ["STANDBY_DB_CLUSTER_ARN"],
            ecs_cluster_name=os.environ["ECS_CLUSTER_NAME"],
            ecs_active_desired=int(os.environ.get("ECS_ACTIVE_DESIRED", "2")),
            ecs_standby_desired=int(os.environ.get("ECS_STANDBY_DESIRED", "1")),
            notices_esm_uuid=os.environ.get("NOTICES_ESM_UUID", ""),
            failover_function_name=os.environ.get("AWS_LAMBDA_FUNCTION_NAME", ""),
            services=svcs,
        )


@dataclasses.dataclass
class StepOutcome:
    step: str
    status: str  # "done" | "skipped" | "refused" | "incomplete" | "failed"
    details: str
    timestamp: str = dataclasses.field(
        default_factory=lambda: dt.datetime.now(dt.timezone.utc).isoformat()
    )


def utc_now_iso() -> str:
    return dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def parse_switch_version(payload: str) -> int:
    match = VERSION_RE.search(payload or "")
    return int(match.group(1)) if match else 0


def format_switch_off_payload(current_payload: str, actor: str, reason: str) -> str:
    next_ver = parse_switch_version(current_payload) + 1
    safe_actor = actor.replace(";", "_").replace("\n", "_")
    safe_reason = reason.replace(";", "_").replace("\n", "_")
    return f"STATE=OFF;v={next_ver};by={safe_actor};at={utc_now_iso()};reason={safe_reason}"


def new_run_id(prefix: str) -> str:
    ts = dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    return f"{prefix}-{ts}-{uuid.uuid4().hex[:8]}"


class RunStateStore:
    """Manages S3 run lock (`runs/<app>/current.json`) and step audit trail (`runs/<app>/<run-id>.json`)."""

    def __init__(self, s3_client: Any, bucket: str) -> None:
        self._s3 = s3_client
        self._bucket = bucket

    def get_text(self, key: str, default: str = "") -> str:
        try:
            resp = self._s3.get_object(Bucket=self._bucket, Key=key)
            body = resp["Body"].read()
            return body.decode("utf-8").strip() if isinstance(body, (bytes, bytearray)) else str(body).strip()
        except Exception:
            return default

    def put_text(self, key: str, text: str, content_type: str = "text/plain; charset=utf-8") -> None:
        self._s3.put_object(
            Bucket=self._bucket,
            Key=key,
            Body=text.encode("utf-8"),
            ContentType=content_type,
            CacheControl="no-store",
        )

    def acquire_lock(self, lock_key: str, run_id: str, owner: str) -> bool:
        existing_raw = self.get_text(lock_key)
        if existing_raw:
            try:
                existing = json.loads(existing_raw)
                if existing.get("status") == "running" and existing.get("runId") != run_id:
                    return False
            except json.JSONDecodeError:
                pass
        lock_doc = {
            "runId": run_id,
            "owner": owner,
            "status": "running",
            "updatedAt": utc_now_iso(),
        }
        self.put_text(lock_key, json.dumps(lock_doc, sort_keys=True), content_type="application/json")
        return True

    def release_lock(self, lock_key: str, run_id: str, final_status: str) -> None:
        doc = {
            "runId": run_id,
            "status": final_status,
            "updatedAt": utc_now_iso(),
        }
        self.put_text(lock_key, json.dumps(doc, sort_keys=True), content_type="application/json")

    def save_audit(self, audit_key: str, audit_doc: dict[str, Any]) -> None:
        self.put_text(audit_key, json.dumps(audit_doc, indent=2, sort_keys=True), content_type="application/json")


def notify_outcome(
    sns_client: Any,
    topic_arn: str,
    *,
    action: str,
    env: str,
    outcome: str,
    run_id: str,
    summary: dict[str, Any],
) -> None:
    subject = f"[{outcome.upper()}] {action} ({env}) run={run_id}"[:100]
    sns_client.publish(
        TopicArn=topic_arn,
        Subject=subject,
        Message=json.dumps(summary, indent=2, sort_keys=True),
    )


def maybe_self_resume(
    lambda_client: Any,
    function_name: str,
    event: dict[str, Any],
    run_id: str,
    completed_steps: list[str],
    resume_count: int,
) -> bool:
    """Re-invoke asynchronously up to MAX_SELF_RESUMES (5) times on `incomplete`/timeout."""
    if not function_name or resume_count >= MAX_SELF_RESUMES:
        return False
    next_event = dict(event)
    next_event["runId"] = run_id
    next_event["completedSteps"] = completed_steps
    next_event["resumeCount"] = resume_count + 1
    lambda_client.invoke(
        FunctionName=function_name,
        InvocationType="Event",
        Payload=json.dumps(next_event).encode("utf-8"),
    )
    return True


def execute_step_sequence(
    step_specs: list[tuple[str, Callable[[], StepOutcome]]],
    *,
    completed_steps: set[str],
    time_remaining_ms: Callable[[], int] | None = None,
    min_remaining_ms: int = 15_000,
) -> tuple[str, list[StepOutcome], list[str]]:
    """Execute ordered idempotent steps, stopping cleanly as `incomplete` if Lambda timeout nears."""
    history: list[StepOutcome] = []
    done_names: list[str] = list(completed_steps)

    for step_name, step_fn in step_specs:
        if step_name in completed_steps:
            history.append(StepOutcome(step_name, "skipped", "Already completed in prior resume"))
            continue

        if time_remaining_ms is not None and time_remaining_ms() < min_remaining_ms:
            history.append(StepOutcome(step_name, "incomplete", "Approaching Lambda timeout; triggering async self-resume"))
            return "incomplete", history, done_names

        try:
            outcome = step_fn()
        except Exception as exc:
            history.append(StepOutcome(step_name, "failed", str(exc)))
            return "failed", history, done_names

        history.append(outcome)
        if outcome.status in {"done", "skipped"}:
            done_names.append(step_name)
        elif outcome.status in {"refused", "incomplete", "failed"}:
            return outcome.status, history, done_names

    return "done", history, done_names
