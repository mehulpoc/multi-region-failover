"""AgentCore Gateway MCP Tool Lambda (`agent-tools`, Section 4.4).

Always calls the PUBLIC Route 53 failover URL (`https://svc-api.<public_domain>`) so
AI booking tools automatically follow APP/service failover to us-west-2 with zero
hardcoded regional endpoints.
"""

from __future__ import annotations

import json
import os
import urllib.request
from typing import Any, Callable


def _default_http_call(
    method: str,
    url: str,
    body: dict[str, Any] | None = None,
    headers: dict[str, str] | None = None,
) -> dict[str, Any]:
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req_headers = {"Content-Type": "application/json", **(headers or {})}
    req = urllib.request.Request(url, data=data, headers=req_headers, method=method)
    with urllib.request.urlopen(req, timeout=15) as resp:  # noqa: S310
        return json.loads(resp.read().decode("utf-8"))


def dispatch_tool(
    tool_name: str,
    arguments: dict[str, Any],
    *,
    public_api_base_url: str,
    idempotency_key: str | None = None,
    http_call: Callable[..., dict[str, Any]] = _default_http_call,
) -> dict[str, Any]:
    base = public_api_base_url.rstrip("/")
    if tool_name == "search_availability":
        hotel = arguments["hotelId"]
        ci = arguments.get("checkIn", "2026-12-10")
        co = arguments.get("checkOut", "2026-12-12")
        return http_call("GET", f"{base}/api/availability?hotelId={hotel}&checkIn={ci}&checkOut={co}")
    if tool_name == "create_quote":
        return http_call("POST", f"{base}/api/quotes", body=arguments)
    if tool_name == "create_booking":
        key = idempotency_key or arguments.get("idempotencyKey")
        if not key:
            raise ValueError("create_booking requires Idempotency-Key (<conversation>-<quoteId>)")
        return http_call("POST", f"{base}/api/bookings", body=arguments, headers={"Idempotency-Key": str(key)})
    if tool_name == "get_booking":
        return http_call("GET", f"{base}/api/bookings/{arguments['bookingId']}")
    raise ValueError(f"Unsupported MCP tool: {tool_name}")


def lambda_handler(
    event: dict[str, Any],
    _context: Any = None,
    *,
    http_call: Callable[..., dict[str, Any]] = _default_http_call,
) -> dict[str, Any]:
    base_url = event.get("publicApiBaseUrl") or os.environ["PUBLIC_API_BASE_URL"]
    tool_name = event["toolName"]
    arguments = event.get("arguments", {})
    idem_key = event.get("idempotencyKey")
    result = dispatch_tool(
        tool_name,
        arguments,
        public_api_base_url=base_url,
        idempotency_key=idem_key,
        http_call=http_call,
    )
    return {"status": "ok", "toolName": tool_name, "result": result}
