"""Read-only S3 switch guard Lambda (PROMPT.md Section 3.2 & T12).

Watches S3 `ObjectCreated:*` notifications on the `switch/` prefix of one switch bucket.
Whenever a switch transitions to `STATE=OFF`, inspects the corresponding peer switch in
the opposite Region's switch bucket. If BOTH Regions are `STATE=OFF` for the same APP or
microservice scope, immediately pages operators via SNS.

Non-negotiable invariants (T12):
  - Strictly READ-ONLY on S3 switch buckets: NEVER calls PutObject, DeleteObject, or
    any Route 53 API.
  - Never attempts to auto-flip switches even when both Regions are OFF; pages humans
    immediately instead.
  - Handles peer-Region unreachability gracefully (logs warning, does not raise/loop).
"""

from __future__ import annotations

import json
import logging
import os
from dataclasses import dataclass
from typing import Any, Callable
from urllib.parse import unquote_plus

LOGGER = logging.getLogger(__name__)
LOGGER.setLevel(logging.INFO)


@dataclass(frozen=True)
class GuardConfig:
    local_bucket_region: str
    peer_bucket_region: str
    local_target_region: str
    peer_target_region: str
    peer_switch_bucket: str
    paging_topic_arn: str

    @classmethod
    def from_env(cls) -> "GuardConfig":
        return cls(
            local_bucket_region=os.environ["LOCAL_BUCKET_REGION"],
            peer_bucket_region=os.environ["PEER_BUCKET_REGION"],
            local_target_region=os.environ["LOCAL_TARGET_REGION"],
            peer_target_region=os.environ["PEER_TARGET_REGION"],
            peer_switch_bucket=os.environ["PEER_SWITCH_BUCKET"],
            paging_topic_arn=os.environ["PAGING_TOPIC_ARN"],
        )


def parse_switch_state(payload: str) -> str:
    """Parse `STATE=<ON|OFF>` from `STATE=ON|OFF;v=<n>;by=...;at=...;reason=...`."""
    for segment in payload.strip().split(";"):
        key, sep, value = segment.partition("=")
        if sep and key.strip().upper() == "STATE":
            return value.strip().upper()
    return "UNKNOWN"


def derive_peer_switch_key(local_key: str, local_target_region: str, peer_target_region: str) -> str | None:
    """Map `switch/<app>[/<svc>]/<local_target_region>` to the peer Region's switch key."""
    if not local_key.startswith("switch/"):
        return None
    suffix = f"/{local_target_region}"
    if not local_key.endswith(suffix):
        return None
    return local_key[: -len(suffix)] + f"/{peer_target_region}"


def extract_scope(switch_key: str) -> str:
    """Extract human-readable scope (e.g., `app1` or `app1/svc-booking`) from a switch key."""
    parts = switch_key.split("/")
    if len(parts) == 3 and parts[0] == "switch":
        return parts[1]
    if len(parts) == 4 and parts[0] == "switch":
        return f"{parts[1]}/{parts[2]}"
    return switch_key


def _default_s3_client(region: str) -> Any:
    import boto3  # Lazy import so unit tests run without boto3 installed.
    from botocore.config import Config

    return boto3.client(
        "s3",
        region_name=region,
        config=Config(connect_timeout=3, read_timeout=5, retries={"max_attempts": 2}),
    )


def _default_sns_client(region: str) -> Any:
    import boto3
    from botocore.config import Config

    return boto3.client(
        "sns",
        region_name=region,
        config=Config(connect_timeout=3, read_timeout=5, retries={"max_attempts": 2}),
    )


def _read_switch_object(s3_client: Any, bucket: str, key: str) -> str:
    response = s3_client.get_object(Bucket=bucket, Key=key)
    body = response["Body"].read()
    return body.decode("utf-8", errors="replace").strip() if isinstance(body, (bytes, bytearray)) else str(body).strip()


def evaluate_record(
    record: dict[str, Any],
    config: GuardConfig,
    s3_factory: Callable[[str], Any] = _default_s3_client,
    sns_factory: Callable[[str], Any] = _default_sns_client,
) -> dict[str, Any]:
    """Inspect a single S3 ObjectCreated record and page if both Regions are OFF."""
    s3_info = record.get("s3", {})
    local_bucket = s3_info.get("bucket", {}).get("name", "")
    raw_key = s3_info.get("object", {}).get("key", "")
    local_key = unquote_plus(raw_key)

    peer_key = derive_peer_switch_key(
        local_key, config.local_target_region, config.peer_target_region
    )
    if peer_key is None:
        LOGGER.info("Ignoring non-matching key '%s'", local_key)
        return {"key": local_key, "status": "ignored"}

    local_s3 = s3_factory(config.local_bucket_region)
    try:
        local_payload = _read_switch_object(local_s3, local_bucket, local_key)
    except Exception as exc:  # pragma: no cover - defensive runtime guard
        LOGGER.warning("Failed reading local switch s3://%s/%s: %s", local_bucket, local_key, exc)
        return {"key": local_key, "status": "local_unreadable", "error": str(exc)}

    local_state = parse_switch_state(local_payload)
    if local_state != "OFF":
        LOGGER.info("Switch %s is %s (no dual-OFF condition).", local_key, local_state)
        return {"key": local_key, "status": "ok", "local_state": local_state}

    peer_s3 = s3_factory(config.peer_bucket_region)
    try:
        peer_payload = _read_switch_object(peer_s3, config.peer_switch_bucket, peer_key)
    except Exception as exc:
        LOGGER.warning(
            "Peer switch s3://%s/%s in %s unreachable (possible peer Region outage): %s",
            config.peer_switch_bucket,
            peer_key,
            config.peer_bucket_region,
            exc,
        )
        return {
            "key": local_key,
            "peer_key": peer_key,
            "status": "peer_unreachable",
            "local_state": local_state,
            "error": str(exc),
        }

    peer_state = parse_switch_state(peer_payload)
    if peer_state != "OFF":
        LOGGER.info(
            "Local switch %s is OFF while peer %s is %s (normal single-Region failover).",
            local_key,
            peer_key,
            peer_state,
        )
        return {
            "key": local_key,
            "peer_key": peer_key,
            "status": "ok",
            "local_state": local_state,
            "peer_state": peer_state,
        }

    # CRITICAL: Both Regions are OFF. Page immediately — NEVER mutate switches.
    scope = extract_scope(local_key)
    alert = {
        "severity": "CRITICAL",
        "alert": "BOTH_REGIONS_SWITCH_OFF",
        "scope": scope,
        "action_taken": "PAGED_ONLY_NO_SWITCH_MUTATION",
        "local": {
            "target_region": config.local_target_region,
            "bucket_region": config.local_bucket_region,
            "bucket": local_bucket,
            "key": local_key,
            "payload": local_payload,
        },
        "peer": {
            "target_region": config.peer_target_region,
            "bucket_region": config.peer_bucket_region,
            "bucket": config.peer_switch_bucket,
            "key": peer_key,
            "payload": peer_payload,
        },
    }
    subject = f"[CRITICAL] Both-Region Switch OFF: {scope}"[:100]
    sns = sns_factory(config.local_bucket_region)
    sns.publish(
        TopicArn=config.paging_topic_arn,
        Subject=subject,
        Message=json.dumps(alert, indent=2, sort_keys=True),
    )
    LOGGER.error("CRITICAL: Both Regions OFF for scope=%s — paged %s", scope, config.paging_topic_arn)
    return {
        "key": local_key,
        "peer_key": peer_key,
        "scope": scope,
        "status": "paged_both_off",
        "local_state": local_state,
        "peer_state": peer_state,
    }


def lambda_handler(
    event: dict[str, Any],
    _context: Any = None,
    *,
    config: GuardConfig | None = None,
    s3_factory: Callable[[str], Any] = _default_s3_client,
    sns_factory: Callable[[str], Any] = _default_sns_client,
) -> dict[str, Any]:
    """AWS Lambda entrypoint for direct S3 switch bucket notifications."""
    resolved_config = config or GuardConfig.from_env()
    records = event.get("Records", [])
    results = [
        evaluate_record(rec, resolved_config, s3_factory=s3_factory, sns_factory=sns_factory)
        for rec in records
    ]
    paged_count = sum(1 for r in results if r.get("status") == "paged_both_off")
    return {
        "checked": len(results),
        "paged": paged_count,
        "results": results,
    }
