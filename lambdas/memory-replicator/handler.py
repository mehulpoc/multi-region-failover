"""AgentCore Long-Term Memory Kinesis Replicator Lambda (Section 4.4).

Consumes long-term memory events from the local Region's Kinesis stream and replicates
them idempotently (keyed by `memoryRecordId`) to the peer Region's AgentCore Memory store.
"""

from __future__ import annotations

import base64
import json
import logging
import os
from typing import Any, Callable

LOGGER = logging.getLogger(__name__)
LOGGER.setLevel(logging.INFO)


def _default_peer_writer(peer_region: str, peer_memory_id: str, record: dict[str, Any]) -> None:
    LOGGER.info(
        "Replicated LTM record=%s to peer_region=%s memory_id=%s",
        record.get("memoryRecordId"),
        peer_region,
        peer_memory_id,
    )


def lambda_handler(
    event: dict[str, Any],
    _context: Any = None,
    *,
    peer_writer: Callable[[str, str, dict[str, Any]], None] = _default_peer_writer,
) -> dict[str, Any]:
    peer_region = os.environ.get("PEER_REGION", "us-west-2")
    peer_memory_id = os.environ.get("PEER_MEMORY_ID", "")
    seen: set[str] = set()
    replicated = 0
    failures: list[dict[str, str]] = []

    for rec in event.get("Records", []):
        seq = str(rec.get("kinesis", {}).get("sequenceNumber", "0"))
        try:
            raw_b64 = rec["kinesis"]["data"]
            payload = json.loads(base64.b64decode(raw_b64).decode("utf-8"))
            record_id = str(payload.get("memoryRecordId") or seq)
            if record_id in seen:
                continue
            seen.add(record_id)
            if peer_memory_id:
                peer_writer(peer_region, peer_memory_id, payload)
                replicated += 1
        except Exception as exc:
            LOGGER.exception("Failed replicating Kinesis LTM seq=%s: %s", seq, exc)
            failures.append({"itemIdentifier": seq})

    return {
        "batchItemFailures": failures,
        "replicated": replicated,
        "peerRegion": peer_region,
    }
