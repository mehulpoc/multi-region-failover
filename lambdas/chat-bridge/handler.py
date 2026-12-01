"""Amazon Connect & Lex V2 Chat/Voice Bridge with Cross-Region Runtime Fallback (Section 4.4 & T8/T15/T16).

Routes Connect/Lex turns to the local Region's AgentCore Runtime first; if the local
runtime or AgentCore VPC endpoint fails (e.g., T8 endpoint cut or Region outage),
automatically falls back to the peer Region's AgentCore Runtime preserving `conversationId`.
"""

from __future__ import annotations

import logging
import os
from typing import Any, Callable

LOGGER = logging.getLogger(__name__)
LOGGER.setLevel(logging.INFO)


def invoke_with_cross_region_fallback(
    payload: dict[str, Any],
    *,
    local_region: str,
    peer_region: str,
    local_endpoint: str,
    peer_endpoint: str,
    invoker: Callable[[str, str, dict[str, Any]], dict[str, Any]],
) -> dict[str, Any]:
    """Try local AgentCore Runtime first; seamlessly fall back to peer Region on error."""
    try:
        resp = invoker(local_region, local_endpoint, payload)
        return {
            "servingRegion": local_region,
            "fallbackUsed": False,
            "conversationId": payload.get("conversationId"),
            "response": resp,
        }
    except Exception as exc:
        LOGGER.warning(
            "Local AgentCore runtime (%s) failed for conversation=%s (%s); falling back to %s",
            local_region,
            payload.get("conversationId"),
            exc,
            peer_region,
        )
        resp = invoker(peer_region, peer_endpoint, payload)
        return {
            "servingRegion": peer_region,
            "fallbackUsed": True,
            "conversationId": payload.get("conversationId"),
            "response": resp,
        }


def _default_runtime_invoker(region: str, endpoint: str, payload: dict[str, Any]) -> dict[str, Any]:
    import json
    import urllib.request

    req = urllib.request.Request(
        endpoint,
        data=json.dumps(payload).encode("utf-8"),
        headers={"Content-Type": "application/json", "X-Target-Region": region},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=15) as resp:  # noqa: S310
        return json.loads(resp.read().decode("utf-8"))


def lambda_handler(
    event: dict[str, Any],
    _context: Any = None,
    *,
    invoker: Callable[[str, str, dict[str, Any]], dict[str, Any]] = _default_runtime_invoker,
) -> dict[str, Any]:
    session_id = (
        event.get("sessionId")
        or event.get("Details", {}).get("ContactData", {}).get("ContactId")
        or event.get("conversationId")
        or "conv-unknown"
    )
    utterance = (
        event.get("inputTranscript")
        or event.get("Details", {}).get("Parameters", {}).get("utterance")
        or event.get("utterance")
        or ""
    )
    channel = event.get("channel", "chat")

    return invoke_with_cross_region_fallback(
        {"conversationId": session_id, "utterance": utterance, "channel": channel},
        local_region=os.environ.get("LOCAL_REGION", "us-east-1"),
        peer_region=os.environ.get("PEER_REGION", "us-west-2"),
        local_endpoint=os.environ.get("LOCAL_RUNTIME_ENDPOINT", "https://runtime.local"),
        peer_endpoint=os.environ.get("PEER_RUNTIME_ENDPOINT", "https://runtime.peer"),
        invoker=invoker,
    )
