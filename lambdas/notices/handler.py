"""Booking confirmation notices Lambda with S3 conditional-put deduplication (Section 1.6 & T6).

Processes SQS batches subscribed to the regional SNS `booking-events` topic.
To guarantee exactly-once notice delivery across Region failovers and during `svc-worker`
SQS fallback (T6), every delivery first claims `notices/<eventId>` in the two-way CRR
documents/ledger bucket using `If-None-Match: *`:
  - First writer wins (HTTP 200) and dispatches the customer confirmation notice.
  - Any subsequent duplicate delivery (same Region retry, cross-Region replay, or
    `svc-worker` fallback) receives `PreconditionFailed` (HTTP 412) and returns
    idempotently without sending a second notice.
"""

from __future__ import annotations

import datetime as dt
import json
import logging
import os
from dataclasses import dataclass
from typing import Any, Callable

LOGGER = logging.getLogger(__name__)
LOGGER.setLevel(logging.INFO)


@dataclass(frozen=True)
class NoticesConfig:
    ledger_bucket: str
    ledger_prefix: str = "notices"
    region_name: str = "us-east-1"

    @classmethod
    def from_env(cls) -> "NoticesConfig":
        return cls(
            ledger_bucket=os.environ["LEDGER_BUCKET"],
            ledger_prefix=os.environ.get("LEDGER_PREFIX", "notices").strip("/"),
            region_name=os.environ.get("REGION_NAME", os.environ.get("AWS_REGION", "us-east-1")),
        )


def _default_s3_client(region: str) -> Any:
    import boto3

    return boto3.client("s3", region_name=region)


def _default_dispatcher(event_payload: dict[str, Any]) -> None:
    LOGGER.info(
        "Dispatched booking confirmation notice for bookingId=%s eventId=%s",
        event_payload.get("bookingId"),
        event_payload.get("eventId"),
    )


def _is_precondition_failed(exc: Exception) -> bool:
    response = getattr(exc, "response", None)
    if isinstance(response, dict):
        code = str(response.get("Error", {}).get("Code", ""))
        status = response.get("ResponseMetadata", {}).get("HTTPStatusCode")
        if code in {"PreconditionFailed", "412"} or status == 412:
            return True
    return "PreconditionFailed" in str(exc) or "412" in str(exc)


def parse_booking_event(body: str) -> dict[str, Any]:
    """Parse raw or SNS-wrapped SQS message body into a booking event dict."""
    parsed = json.loads(body)
    if isinstance(parsed, dict) and "Message" in parsed and isinstance(parsed["Message"], str):
        parsed = json.loads(parsed["Message"])
    if not isinstance(parsed, dict):
        raise ValueError("Booking event payload must be a JSON object")
    event_id = parsed.get("eventId") or parsed.get("bookingId")
    if not event_id:
        raise ValueError("Booking event missing required eventId/bookingId")
    parsed["eventId"] = str(event_id)
    return parsed


def claim_and_deliver_notice(
    event_payload: dict[str, Any],
    config: NoticesConfig,
    *,
    s3_client: Any,
    dispatcher: Callable[[dict[str, Any]], None] = _default_dispatcher,
    consumer_id: str = "notices-lambda",
) -> str:
    """Atomically claim `notices/<eventId>` with IfNoneMatch='*' and dispatch once."""
    event_id = str(event_payload["eventId"])
    key = f"{config.ledger_prefix}/{event_id}"
    ledger_record = {
        "eventId": event_id,
        "bookingId": event_payload.get("bookingId"),
        "consumer": consumer_id,
        "region": config.region_name,
        "deliveredAt": dt.datetime.now(dt.timezone.utc).isoformat(),
    }

    try:
        s3_client.put_object(
            Bucket=config.ledger_bucket,
            Key=key,
            Body=json.dumps(ledger_record, sort_keys=True).encode("utf-8"),
            ContentType="application/json",
            IfNoneMatch="*",
        )
    except Exception as exc:
        if _is_precondition_failed(exc):
            LOGGER.info("Duplicate notice skipped via S3 conditional ledger: %s", key)
            return "duplicate_skipped"
        raise

    dispatcher(event_payload)
    return "delivered"


def lambda_handler(
    event: dict[str, Any],
    _context: Any = None,
    *,
    config: NoticesConfig | None = None,
    s3_factory: Callable[[str], Any] = _default_s3_client,
    dispatcher: Callable[[dict[str, Any]], None] = _default_dispatcher,
) -> dict[str, Any]:
    """SQS partial-batch-failure handler (`ReportBatchItemFailures`)."""
    cfg = config or NoticesConfig.from_env()
    s3_client = s3_factory(cfg.region_name)

    batch_item_failures: list[dict[str, str]] = []
    delivered = 0
    duplicates = 0

    for record in event.get("Records", []):
        msg_id = str(record.get("messageId", "unknown"))
        try:
            payload = parse_booking_event(record.get("body", "{}"))
            outcome = claim_and_deliver_notice(
                payload,
                cfg,
                s3_client=s3_client,
                dispatcher=dispatcher,
            )
            if outcome == "delivered":
                delivered += 1
            else:
                duplicates += 1
        except Exception as exc:
            LOGGER.exception("Failed processing SQS messageId=%s: %s", msg_id, exc)
            batch_item_failures.append({"itemIdentifier": msg_id})

    return {
        "batchItemFailures": batch_item_failures,
        "summary": {
            "delivered": delivered,
            "duplicatesSkipped": duplicates,
            "failed": len(batch_item_failures),
        },
    }
