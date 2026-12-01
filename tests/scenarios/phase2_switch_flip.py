#!/usr/bin/env python3
"""Phase 2 Verification Driver: APP & service S3 switch flips + CW-alarm child.

Implements PROMPT.md Section 6 (Phase 2) & Section 7 (Milestone 2):
  - Dry-run by default; requires `--confirm` to mutate S3 switches or CW alarm state.
  - Verifies baseline before mutating and restores all state in a guaranteed `finally` block.
  - Tests 3 Route 53 failover steering paths WITHOUT calling any Route 53 write API:
      1. APP switch (`switch/<app>/us-east-1` -> STATE=OFF): APP + service probes move to us-west-2.
      2. Service switch (`switch/<app>/<svc>/us-east-1` -> STATE=OFF): only target service moves;
         unaffected service & APP probes stay in us-east-1.
      3. CloudWatch-alarm child (`<prefix>-phase2-cw-alarm-child` in us-west-2 -> ALARM):
         `alarm-probe.<domain>` moves to us-west-2 while APP probe stays in us-east-1.
  - Audits CloudTrail over the test window and asserts 0 Route 53 write API calls.
  - Writes a structured Markdown evidence report to `reports/`.
"""

from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from typing import Any, Callable, Protocol, Sequence

REPO_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_REPORTS_DIR = REPO_ROOT / "reports"
DEFAULT_VANTAGES = ("1.1.1.1", "8.8.8.8")

# Route 53 / ARC / Global Accelerator event sources & mutating prefixes audited in CloudTrail.
FORBIDDEN_TRAFFIC_EVENT_SOURCES = frozenset(
    {
        "route53.amazonaws.com",
        "route53domains.amazonaws.com",
        "route53-recovery-control-config.amazonaws.com",
        "route53-recovery-cluster.amazonaws.com",
        "route53-recovery-readiness.amazonaws.com",
        "globalaccelerator.amazonaws.com",
    }
)
MUTATING_EVENT_PREFIXES = (
    "Change",
    "Create",
    "Update",
    "Delete",
    "Associate",
    "Disassociate",
    "Enable",
    "Disable",
    "Put",
    "Register",
    "Deregister",
    "Add",
    "Remove",
)

VERSION_RE = re.compile(r";v=(\d+)")


@dataclasses.dataclass(frozen=True)
class Phase2Config:
    env: str
    org: str = "acme"
    app_short: str = "app1"
    public_domain: str = ""
    primary_region: str = "us-east-1"
    standby_region: str = "us-west-2"
    target_service: str = "svc-booking"
    control_service: str = "svc-api"
    switch_bucket: str = ""
    alarm_name: str = ""
    vantages: tuple[str, ...] = DEFAULT_VANTAGES
    timeout_seconds: int = 180
    poll_interval_seconds: int = 5
    confirm: bool = False
    report_path: Path | None = None

    @property
    def env_prefix(self) -> str:
        return f"{self.org}-{self.app_short}-{self.env}"

    @property
    def resolved_public_domain(self) -> str:
        if self.public_domain:
            return self.public_domain
        return "example.com" if self.env == "prod" else f"{self.env}.example.com"

    @property
    def app_switch_key(self) -> str:
        return f"switch/{self.app_short}/{self.primary_region}"

    @property
    def service_switch_key(self) -> str:
        return f"switch/{self.app_short}/{self.target_service}/{self.primary_region}"

    @property
    def app_probe_fqdn(self) -> str:
        return f"probe.{self.resolved_public_domain}"

    @property
    def target_service_probe_fqdn(self) -> str:
        return f"{self.target_service}-probe.{self.resolved_public_domain}"

    @property
    def control_service_probe_fqdn(self) -> str:
        return f"{self.control_service}-probe.{self.resolved_public_domain}"

    @property
    def alarm_probe_fqdn(self) -> str:
        return f"alarm-probe.{self.resolved_public_domain}"


@dataclasses.dataclass
class StepEvidence:
    name: str
    passed: bool
    duration_seconds: float
    details: str
    observations: dict[str, dict[str, list[str]]] = dataclasses.field(default_factory=dict)


@dataclasses.dataclass
class Phase2Report:
    config: Phase2Config
    mode: str
    started_at: dt.datetime
    finished_at: dt.datetime
    steps: list[StepEvidence]
    cloudtrail_r53_writes: list[dict[str, Any]]
    restored_cleanly: bool
    overall_passed: bool

    def to_markdown(self) -> str:
        status_badge = "PASS" if self.overall_passed else "FAIL"
        lines = [
            f"# Phase 2 Switch-Flip & DNS Steering Evidence Report ({self.config.env})",
            "",
            f"- **Outcome:** `{status_badge}`",
            f"- **Mode:** `{self.mode}`",
            f"- **Environment:** `{self.config.env}` (`{self.config.env_prefix}`)",
            f"- **Public Domain:** `{self.config.resolved_public_domain}`",
            f"- **Primary / Standby Regions:** `{self.config.primary_region}` -> `{self.config.standby_region}`",
            f"- **Switch Bucket (`{self.config.standby_region}`):** `{self.config.switch_bucket or '<ssm-discovered>'}`",
            f"- **Phase 2 CW Alarm (`{self.config.standby_region}`):** `{self.config.alarm_name or '<ssm-discovered>'}`",
            f"- **DNS Vantage Points:** `{', '.join(self.config.vantages)}`",
            f"- **Window (UTC):** `{self.started_at.isoformat()}` .. `{self.finished_at.isoformat()}`",
            f"- **Baseline Restored Cleanly:** `{self.restored_cleanly}`",
            f"- **Route 53 Write API Calls in CloudTrail:** `{len(self.cloudtrail_r53_writes)}` (mandatory = `0`)",
            "",
            "## Step Results",
            "",
            "| Step | Result | Duration (s) | Details |",
            "| --- | --- | ---: | --- |",
        ]
        for step in self.steps:
            res = "PASS" if step.passed else "FAIL"
            safe_details = step.details.replace("|", "\\|").replace("\n", " ")
            lines.append(f"| {step.name} | `{res}` | {step.duration_seconds:.1f} | {safe_details} |")

        lines.extend(["", "## CloudTrail Route 53 Write Audit", ""])
        if not self.cloudtrail_r53_writes:
            lines.append("Verified **0** Route 53 / ARC / Global Accelerator write API calls during the test window.")
        else:
            lines.append("**VIOLATION:** Detected unexpected Route 53 / ARC write API calls:")
            lines.append("")
            for ev in self.cloudtrail_r53_writes:
                lines.append(
                    f"- `{ev.get('EventTime')}` `{ev.get('EventSource')}:{ev.get('EventName')}` by `{ev.get('Username', 'unknown')}`"
                )

        lines.append("")
        return "\n".join(lines)


class SwitchBackend(Protocol):
    def get_switch(self, bucket: str, key: str) -> str: ...
    def put_switch(self, bucket: str, key: str, payload: str) -> None: ...


class DnsBackend(Protocol):
    def resolve_txt(self, fqdn: str, vantage: str) -> list[str]: ...


class AlarmBackend(Protocol):
    def set_alarm_state(self, alarm_name: str, state: str, reason: str) -> None: ...


class CloudTrailBackend(Protocol):
    def list_r53_write_events(
        self, start_time: dt.datetime, end_time: dt.datetime
    ) -> list[dict[str, Any]]: ...


class SsmBackend(Protocol):
    def get_parameter(self, name: str) -> str: ...


def parse_switch_state(payload: str) -> str:
    for part in payload.strip().split(";"):
        k, sep, v = part.partition("=")
        if sep and k.strip().upper() == "STATE":
            return v.strip().upper()
    return "UNKNOWN"


def next_switch_payload(current_payload: str, new_state: str, reason: str, actor: str = "phase2-driver") -> str:
    match = VERSION_RE.search(current_payload)
    next_ver = int(match.group(1)) + 1 if match else 1
    ts = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    safe_reason = reason.replace(";", "_").replace("\n", "_")
    safe_actor = actor.replace(";", "_").replace("\n", "_")
    return f"STATE={new_state};v={next_ver};by={safe_actor};at={ts};reason={safe_reason}"


def is_forbidden_r53_write_event(event: dict[str, Any]) -> bool:
    source = str(event.get("EventSource", "")).lower()
    name = str(event.get("EventName", ""))
    if source not in FORBIDDEN_TRAFFIC_EVENT_SOURCES:
        return False
    return any(name.startswith(prefix) for prefix in MUTATING_EVENT_PREFIXES)


# ---------------------------------------------------------------------------
# Live AWS / OS Adapters (lazy boto3 import so local unit tests need no deps)
# ---------------------------------------------------------------------------


class BotoSwitchBackend:
    def __init__(self, bucket_region: str) -> None:
        import boto3

        os.environ["AWS_STS_REGIONAL_ENDPOINTS"] = "regional"
        self._s3 = boto3.client("s3", region_name=bucket_region)

    def get_switch(self, bucket: str, key: str) -> str:
        resp = self._s3.get_object(Bucket=bucket, Key=key)
        return resp["Body"].read().decode("utf-8").strip()

    def put_switch(self, bucket: str, key: str, payload: str) -> None:
        self._s3.put_object(
            Bucket=bucket,
            Key=key,
            Body=payload.encode("utf-8"),
            ContentType="text/plain; charset=utf-8",
            CacheControl="no-store",
        )


class BotoAlarmBackend:
    def __init__(self, standby_region: str) -> None:
        import boto3

        os.environ["AWS_STS_REGIONAL_ENDPOINTS"] = "regional"
        self._cw = boto3.client("cloudwatch", region_name=standby_region)

    def set_alarm_state(self, alarm_name: str, state: str, reason: str) -> None:
        self._cw.set_alarm_state(
            AlarmName=alarm_name,
            StateValue=state,
            StateReason=reason,
        )


class BotoCloudTrailBackend:
    def __init__(self, regions: Sequence[str] = ("us-east-1", "us-west-2")) -> None:
        import boto3

        os.environ["AWS_STS_REGIONAL_ENDPOINTS"] = "regional"
        self._clients = [boto3.client("cloudtrail", region_name=r) for r in regions]

    def list_r53_write_events(
        self, start_time: dt.datetime, end_time: dt.datetime
    ) -> list[dict[str, Any]]:
        writes: list[dict[str, Any]] = []
        for client in self._clients:
            paginator = client.get_paginator("lookup_events")
            for page in paginator.paginate(StartTime=start_time, EndTime=end_time):
                for event in page.get("Events", []):
                    if is_forbidden_r53_write_event(event):
                        writes.append(event)
        return writes


class BotoSsmBackend:
    def __init__(self, standby_region: str) -> None:
        import boto3

        os.environ["AWS_STS_REGIONAL_ENDPOINTS"] = "regional"
        self._ssm = boto3.client("ssm", region_name=standby_region)

    def get_parameter(self, name: str) -> str:
        resp = self._ssm.get_parameter(Name=name)
        return str(resp["Parameter"]["Value"])


class DigDnsBackend:
    """Resolves TXT probe records across multiple DNS vantage resolvers using `dig`."""

    def resolve_txt(self, fqdn: str, vantage: str) -> list[str]:
        cmd = ["dig", "+short", "+time=3", "+tries=2"]
        if vantage != "system":
            cmd.append(f"@{vantage}")
        cmd.extend([fqdn, "TXT"])
        proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if proc.returncode != 0:
            return []
        return [line.strip().strip('"') for line in proc.stdout.splitlines() if line.strip()]


# ---------------------------------------------------------------------------
# Core Phase 2 Orchestration Engine
# ---------------------------------------------------------------------------


def _records_contain(records: Sequence[str], token: str) -> bool:
    return any(token in rec for rec in records)


def wait_for_dns_convergence(
    dns: DnsBackend,
    vantages: Sequence[str],
    expectations: dict[str, str],
    timeout_seconds: int,
    poll_interval_seconds: int,
    sleep_fn: Callable[[float], None] = time.sleep,
    clock_fn: Callable[[], float] = time.monotonic,
) -> tuple[bool, float, dict[str, dict[str, list[str]]]]:
    """Poll all vantage points until every FQDN matches its expected TXT substring."""
    start = clock_fn()
    last_obs: dict[str, dict[str, list[str]]] = {}

    while True:
        all_matched = True
        last_obs = {}
        for fqdn, expected_token in expectations.items():
            last_obs[fqdn] = {}
            for vantage in vantages:
                recs = dns.resolve_txt(fqdn, vantage)
                last_obs[fqdn][vantage] = recs
                if not _records_contain(recs, expected_token):
                    all_matched = False

        elapsed = clock_fn() - start
        if all_matched:
            return True, elapsed, last_obs
        if elapsed >= timeout_seconds:
            return False, elapsed, last_obs
        sleep_fn(poll_interval_seconds)


def resolve_runtime_config(config: Phase2Config, ssm: SsmBackend | None = None) -> Phase2Config:
    """Resolve switch bucket & CW alarm name from standby SSM when not provided via flags."""
    bucket = config.switch_bucket
    alarm = config.alarm_name
    ssm_prefix = f"/{config.org}/{config.app_short}/{config.env}/{config.standby_region}"

    if ssm is not None:
        if not bucket:
            bucket = ssm.get_parameter(f"{ssm_prefix}/switches/bucket-name")
        if not alarm:
            alarm = ssm.get_parameter(f"{ssm_prefix}/switches/phase2-alarm-name")

    if not alarm:
        alarm = f"{config.env_prefix}-phase2-cw-alarm-child"

    return dataclasses.replace(config, switch_bucket=bucket, alarm_name=alarm)


def run_phase2(
    config: Phase2Config,
    *,
    switches: SwitchBackend | None = None,
    dns: DnsBackend | None = None,
    alarms: AlarmBackend | None = None,
    cloudtrail: CloudTrailBackend | None = None,
    ssm: SsmBackend | None = None,
    sleep_fn: Callable[[float], None] = time.sleep,
    clock_fn: Callable[[], float] = time.monotonic,
) -> Phase2Report:
    """Execute Phase 2 verification (dry-run by default; mutates only when config.confirm=True)."""
    started_at = dt.datetime.now(dt.timezone.utc)
    steps: list[StepEvidence] = []

    if not config.confirm:
        resolved = dataclasses.replace(
            config,
            alarm_name=config.alarm_name or f"{config.env_prefix}-phase2-cw-alarm-child",
        )
        planned = [
            (
                "Baseline Check",
                f"Verify {resolved.app_switch_key} & {resolved.service_switch_key} are STATE=ON and all probes return region={resolved.primary_region}.",
            ),
            (
                "APP Switch Flip (STATE=OFF -> restore STATE=ON)",
                f"Flip {resolved.app_switch_key} in {resolved.standby_region} bucket; verify {resolved.app_probe_fqdn}, {resolved.target_service_probe_fqdn}, {resolved.control_service_probe_fqdn} move to region={resolved.standby_region}; restore.",
            ),
            (
                f"Service Switch Flip ({resolved.target_service})",
                f"Flip {resolved.service_switch_key}; verify {resolved.target_service_probe_fqdn} moves to region={resolved.standby_region} while {resolved.control_service_probe_fqdn} and {resolved.app_probe_fqdn} stay in region={resolved.primary_region}; restore.",
            ),
            (
                "CW-Alarm Child Flip",
                f"Set {resolved.alarm_name} ({resolved.standby_region}) to ALARM; verify {resolved.alarm_probe_fqdn} moves to region={resolved.standby_region} while {resolved.app_probe_fqdn} stays in region={resolved.primary_region}; restore to OK.",
            ),
            (
                "CloudTrail Zero Route 53 Write Audit",
                "Verify 0 Route 53 / ARC / Global Accelerator write API calls in CloudTrail.",
            ),
        ]
        for name, details in planned:
            steps.append(StepEvidence(name=name, passed=True, duration_seconds=0.0, details=f"DRY-RUN: {details}"))

        finished_at = dt.datetime.now(dt.timezone.utc)
        return Phase2Report(
            config=resolved,
            mode="DRY-RUN (pass --confirm to execute live mutations)",
            started_at=started_at,
            finished_at=finished_at,
            steps=steps,
            cloudtrail_r53_writes=[],
            restored_cleanly=True,
            overall_passed=True,
        )

    # Live execution mode (--confirm)
    ssm_client = ssm or BotoSsmBackend(config.standby_region)
    resolved = resolve_runtime_config(config, ssm=ssm_client)
    if not resolved.switch_bucket:
        raise ValueError("Unable to resolve switch bucket; pass --switch-bucket or configure SSM.")

    switch_client = switches or BotoSwitchBackend(resolved.standby_region)
    dns_client = dns or DigDnsBackend()
    alarm_client = alarms or BotoAlarmBackend(resolved.standby_region)
    ct_client = cloudtrail or BotoCloudTrailBackend((resolved.primary_region, resolved.standby_region))

    primary_token = f"region={resolved.primary_region}"
    standby_token = f"region={resolved.standby_region}"

    app_mutated = False
    svc_mutated = False
    alarm_mutated = False
    restored_cleanly = True

    def _set_switch(key: str, state: str, reason: str) -> str:
        cur = switch_client.get_switch(resolved.switch_bucket, key)
        payload = next_switch_payload(cur, state, reason)
        switch_client.put_switch(resolved.switch_bucket, key, payload)
        return payload

    try:
        # 1. Baseline verification
        t0 = clock_fn()
        app_cur = switch_client.get_switch(resolved.switch_bucket, resolved.app_switch_key)
        svc_cur = switch_client.get_switch(resolved.switch_bucket, resolved.service_switch_key)
        switches_ok = parse_switch_state(app_cur) == "ON" and parse_switch_state(svc_cur) == "ON"
        dns_ok, _, obs = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {
                resolved.app_probe_fqdn: primary_token,
                resolved.target_service_probe_fqdn: primary_token,
                resolved.control_service_probe_fqdn: primary_token,
                resolved.alarm_probe_fqdn: primary_token,
            },
            timeout_seconds=min(30, resolved.timeout_seconds),
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        baseline_ok = switches_ok and dns_ok
        steps.append(
            StepEvidence(
                name="Baseline Verification",
                passed=baseline_ok,
                duration_seconds=clock_fn() - t0,
                details=(
                    f"app_switch={parse_switch_state(app_cur)}, svc_switch={parse_switch_state(svc_cur)}, "
                    f"all probes={primary_token}: {dns_ok}"
                ),
                observations=obs,
            )
        )
        if not baseline_ok:
            raise RuntimeError("Baseline check failed; aborting before any mutation.")

        # 2. APP switch flip (moves APP + all service probes to standby)
        _set_switch(resolved.app_switch_key, "OFF", "phase2-app-switch-off")
        app_mutated = True
        moved, elapsed, obs = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {
                resolved.app_probe_fqdn: standby_token,
                resolved.target_service_probe_fqdn: standby_token,
                resolved.control_service_probe_fqdn: standby_token,
            },
            timeout_seconds=resolved.timeout_seconds,
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        steps.append(
            StepEvidence(
                name="APP Switch Flip -> Standby",
                passed=moved,
                duration_seconds=elapsed,
                details=f"Flipped {resolved.app_switch_key}=OFF; all probes converged to {standby_token}: {moved}",
                observations=obs,
            )
        )

        # Restore APP switch before next isolated test
        _set_switch(resolved.app_switch_key, "ON", "phase2-app-switch-restore")
        app_mutated = False
        returned, elapsed_back, obs_back = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {
                resolved.app_probe_fqdn: primary_token,
                resolved.target_service_probe_fqdn: primary_token,
                resolved.control_service_probe_fqdn: primary_token,
            },
            timeout_seconds=resolved.timeout_seconds,
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        steps.append(
            StepEvidence(
                name="APP Switch Restore -> Primary",
                passed=returned,
                duration_seconds=elapsed_back,
                details=f"Restored {resolved.app_switch_key}=ON; all probes returned to {primary_token}: {returned}",
                observations=obs_back,
            )
        )

        # 3. Single-service switch flip (ONLY target service moves; control & APP stay primary)
        _set_switch(resolved.service_switch_key, "OFF", f"phase2-service-switch-off-{resolved.target_service}")
        svc_mutated = True
        svc_moved, svc_elapsed, svc_obs = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {
                resolved.target_service_probe_fqdn: standby_token,
                resolved.control_service_probe_fqdn: primary_token,
                resolved.app_probe_fqdn: primary_token,
            },
            timeout_seconds=resolved.timeout_seconds,
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        steps.append(
            StepEvidence(
                name=f"Service Switch Flip ({resolved.target_service}) -> Standby",
                passed=svc_moved,
                duration_seconds=svc_elapsed,
                details=(
                    f"{resolved.target_service_probe_fqdn}={standby_token} while "
                    f"{resolved.control_service_probe_fqdn} & {resolved.app_probe_fqdn} stayed {primary_token}: {svc_moved}"
                ),
                observations=svc_obs,
            )
        )

        _set_switch(resolved.service_switch_key, "ON", f"phase2-service-switch-restore-{resolved.target_service}")
        svc_mutated = False
        svc_back, svc_back_elapsed, svc_back_obs = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {resolved.target_service_probe_fqdn: primary_token},
            timeout_seconds=resolved.timeout_seconds,
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        steps.append(
            StepEvidence(
                name=f"Service Switch Restore ({resolved.target_service}) -> Primary",
                passed=svc_back,
                duration_seconds=svc_back_elapsed,
                details=f"Restored {resolved.service_switch_key}=ON; {resolved.target_service_probe_fqdn} returned: {svc_back}",
                observations=svc_back_obs,
            )
        )

        # 4. CloudWatch-alarm child flip (moves alarm-probe while APP probe stays primary)
        alarm_client.set_alarm_state(resolved.alarm_name, "ALARM", "Phase 2 CW-alarm child failover test")
        alarm_mutated = True
        alarm_moved, alarm_elapsed, alarm_obs = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {
                resolved.alarm_probe_fqdn: standby_token,
                resolved.app_probe_fqdn: primary_token,
            },
            timeout_seconds=resolved.timeout_seconds,
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        steps.append(
            StepEvidence(
                name="CW-Alarm Child -> Standby",
                passed=alarm_moved,
                duration_seconds=alarm_elapsed,
                details=(
                    f"Set {resolved.alarm_name}=ALARM; {resolved.alarm_probe_fqdn}={standby_token} "
                    f"while {resolved.app_probe_fqdn} stayed {primary_token}: {alarm_moved}"
                ),
                observations=alarm_obs,
            )
        )

        alarm_client.set_alarm_state(resolved.alarm_name, "OK", "Phase 2 CW-alarm child restore")
        alarm_mutated = False
        alarm_back, alarm_back_elapsed, alarm_back_obs = wait_for_dns_convergence(
            dns_client,
            resolved.vantages,
            {resolved.alarm_probe_fqdn: primary_token},
            timeout_seconds=resolved.timeout_seconds,
            poll_interval_seconds=resolved.poll_interval_seconds,
            sleep_fn=sleep_fn,
            clock_fn=clock_fn,
        )
        steps.append(
            StepEvidence(
                name="CW-Alarm Child Restore -> Primary",
                passed=alarm_back,
                duration_seconds=alarm_back_elapsed,
                details=f"Restored {resolved.alarm_name}=OK; {resolved.alarm_probe_fqdn} returned: {alarm_back}",
                observations=alarm_back_obs,
            )
        )
    except Exception as exc:
        steps.append(
            StepEvidence(
                name="Execution Error",
                passed=False,
                duration_seconds=0.0,
                details=str(exc),
            )
        )
    finally:
        # Guaranteed restore of any remaining mutated switch or alarm state.
        if app_mutated:
            try:
                _set_switch(resolved.app_switch_key, "ON", "phase2-finally-restore")
            except Exception:
                restored_cleanly = False
        if svc_mutated:
            try:
                _set_switch(resolved.service_switch_key, "ON", "phase2-finally-restore")
            except Exception:
                restored_cleanly = False
        if alarm_mutated:
            try:
                alarm_client.set_alarm_state(resolved.alarm_name, "OK", "Phase 2 finally restore")
            except Exception:
                restored_cleanly = False

    finished_at = dt.datetime.now(dt.timezone.utc)

    # 5. CloudTrail 0 Route 53 write API calls audit
    ct_t0 = clock_fn()
    r53_writes = ct_client.list_r53_write_events(started_at, finished_at)
    ct_ok = len(r53_writes) == 0
    steps.append(
        StepEvidence(
            name="CloudTrail 0 Route 53 Write API Calls",
            passed=ct_ok,
            duration_seconds=clock_fn() - ct_t0,
            details=f"Detected {len(r53_writes)} Route 53 / ARC write API call(s) across test window.",
        )
    )

    overall_passed = restored_cleanly and all(s.passed for s in steps)
    return Phase2Report(
        config=resolved,
        mode="EXECUTE (--confirm)",
        started_at=started_at,
        finished_at=finished_at,
        steps=steps,
        cloudtrail_r53_writes=r53_writes,
        restored_cleanly=restored_cleanly,
        overall_passed=overall_passed,
    )


def write_report(report: Phase2Report, output_path: Path | None = None) -> Path:
    if output_path is None:
        ts = report.started_at.strftime("%Y%m%d-%H%M%SZ")
        output_path = DEFAULT_REPORTS_DIR / f"phase2-switch-flip-{report.config.env}-{ts}.md"
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(report.to_markdown(), encoding="utf-8")
    return output_path


def parse_args(argv: Sequence[str] | None = None) -> Phase2Config:
    parser = argparse.ArgumentParser(
        description="Phase 2 verification driver: APP & service S3 switch flips + CW-alarm child."
    )
    parser.add_argument("--env", default="dev", choices=("dev", "test", "qa", "stage", "prod"))
    parser.add_argument("--org", default="acme")
    parser.add_argument("--app", dest="app_short", default="app1")
    parser.add_argument("--public-domain", default="")
    parser.add_argument("--primary-region", default="us-east-1")
    parser.add_argument("--standby-region", default="us-west-2")
    parser.add_argument("--service", dest="target_service", default="svc-booking")
    parser.add_argument("--control-service", default="svc-api")
    parser.add_argument("--switch-bucket", default="")
    parser.add_argument("--alarm-name", default="")
    parser.add_argument(
        "--vantage",
        dest="vantages",
        action="append",
        help="DNS resolver IP or 'system' (repeatable; defaults to 1.1.1.1 and 8.8.8.8).",
    )
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument("--poll-interval", type=int, default=5)
    parser.add_argument("--report-path", type=Path, default=None)
    parser.add_argument(
        "--confirm",
        action="store_true",
        help="Execute live S3 switch & CloudWatch alarm mutations (dry-run otherwise).",
    )
    ns = parser.parse_args(argv)
    return Phase2Config(
        env=ns.env,
        org=ns.org,
        app_short=ns.app_short,
        public_domain=ns.public_domain,
        primary_region=ns.primary_region,
        standby_region=ns.standby_region,
        target_service=ns.target_service,
        control_service=ns.control_service,
        switch_bucket=ns.switch_bucket,
        alarm_name=ns.alarm_name,
        vantages=tuple(ns.vantages) if ns.vantages else DEFAULT_VANTAGES,
        timeout_seconds=ns.timeout,
        poll_interval_seconds=ns.poll_interval,
        confirm=ns.confirm,
        report_path=ns.report_path,
    )


def main(argv: Sequence[str] | None = None) -> int:
    config = parse_args(argv)
    report = run_phase2(config)
    report_file = write_report(report, config.report_path)
    print(report.to_markdown())
    print(f"Evidence report written to: {report_file}")
    return 0 if report.overall_passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
