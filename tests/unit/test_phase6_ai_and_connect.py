"""Unit tests for Milestone 6 AI Concierge, Booking Agent, Lambdas, agent_chat, and T7/T8/T15/T16."""

from __future__ import annotations

import base64
import importlib.util
import json
import os
import sys
import unittest
from pathlib import Path
from typing import Any

REPO_ROOT = Path(__file__).resolve().parents[2]


def _load_module(alias: str, rel_path: str) -> Any:
    spec = importlib.util.spec_from_file_location(alias, REPO_ROOT / rel_path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    sys.modules[alias] = mod
    spec.loader.exec_module(mod)
    return mod


booking_agent = _load_module("booking_agent_runtime", "agents/booking-agent/agent.py")
agent_tools = _load_module("agent_tools_handler", "lambdas/agent-tools/handler.py")
chat_bridge = _load_module("chat_bridge_handler", "lambdas/chat-bridge/handler.py")
memory_repl = _load_module("memory_replicator_handler", "lambdas/memory-replicator/handler.py")

sys.path.insert(0, str(REPO_ROOT / "tools"))
sys.path.insert(0, str(REPO_ROOT / "tests" / "scenarios"))

import agent_chat  # noqa: E402
import t7_bedrock_fault as t7  # noqa: E402
import t8_agentcore_vpce_cut as t8  # noqa: E402
import t15_chat_booking_switchover as t15  # noqa: E402
import t16_voice_booking_switchover as t16  # noqa: E402


class TestBookingAgentAndAiLambdas(unittest.TestCase):
    def test_agent_enforces_explicit_quote_confirmation_idempotency_and_catchup(self) -> None:
        east_store = booking_agent.InMemoryStore("us-east-1")
        west_store = booking_agent.InMemoryStore("us-west-2")
        calls: list[tuple[str, str | None]] = []
        created: dict[str, dict[str, Any]] = {}

        class FakeGateway:
            def invoke_tool(
                self, tool_name: str, payload: dict[str, Any], idempotency_key: str | None = None
            ) -> dict[str, Any]:
                calls.append((tool_name, idempotency_key))
                if tool_name == "create_quote":
                    return {"quoteId": "qt-77", "hotelId": payload["hotelId"], "rooms": 1, "totalCents": 49280}
                if tool_name == "create_booking":
                    assert idempotency_key is not None
                    if idempotency_key not in created:
                        created[idempotency_key] = {"bookingId": "bk-77", "status": "CONFIRMED"}
                    return created[idempotency_key]
                raise AssertionError(tool_name)

        # Quote in us-east-1 WITHOUT writing to west_store yet (simulating missed async write before T8 catch-up).
        east_only = booking_agent.BookingAgentRuntime(
            "us-east-1", booking_agent.DualRegionMemoryClient(east_store, None), FakeGateway()
        )
        quoted = east_only.quote_stay("conv-42", "hotel-1")
        self.assertEqual(quoted["quote"]["quoteId"], "qt-77")
        self.assertIsNone(west_store.load("conv-42"))

        # Standby agent in us-west-2 catches up memory from east_store at read time!
        west_agent = booking_agent.BookingAgentRuntime(
            "us-west-2", booking_agent.DualRegionMemoryClient(west_store, east_store), FakeGateway()
        )

        # Refuses unconfirmed booking
        with self.assertRaises(PermissionError):
            west_agent.confirm_and_book("conv-42", "qt-77", "g@example.com", user_confirmed=False)

        # Refuses mismatched quoteId
        with self.assertRaises(ValueError):
            west_agent.confirm_and_book("conv-42", "qt-wrong", "g@example.com", user_confirmed=True)

        # Explicit confirmation books with exact `<conversation>-<quoteId>` idempotency key
        booked = west_agent.confirm_and_book("conv-42", "qt-77", "g@example.com", user_confirmed=True)
        self.assertEqual(booked["idempotencyKey"], "conv-42-qt-77")
        self.assertEqual(booked["booking"]["bookingId"], "bk-77")
        self.assertIsNotNone(west_store.load("conv-42"))
        self.assertIn(("create_booking", "conv-42-qt-77"), calls)

    def test_agent_tools_calls_public_failover_url_and_requires_idempotency_key(self) -> None:
        recorded: list[tuple[str, str, dict[str, str] | None]] = []

        def fake_http(method: str, url: str, body: Any = None, headers: Any = None) -> dict[str, Any]:
            recorded.append((method, url, headers))
            return {"ok": True, "bookingId": "bk-1"}

        res = agent_tools.lambda_handler(
            {
                "publicApiBaseUrl": "https://svc-api.qa.example.com",
                "toolName": "create_booking",
                "arguments": {"quoteId": "qt-1", "hotelId": "hotel-1"},
                "idempotencyKey": "conv-1-qt-1",
            },
            http_call=fake_http,
        )
        self.assertEqual(res["status"], "ok")
        self.assertEqual(recorded[0][1], "https://svc-api.qa.example.com/api/bookings")
        self.assertEqual(recorded[0][2], {"Idempotency-Key": "conv-1-qt-1"})

        with self.assertRaises(ValueError):
            agent_tools.dispatch_tool(
                "create_booking",
                {"quoteId": "qt-1"},
                public_api_base_url="https://svc-api.qa.example.com",
                http_call=fake_http,
            )

    def test_chat_bridge_falls_back_cross_region_on_vpce_cut(self) -> None:
        def flaky_invoker(region: str, _endpoint: str, payload: dict[str, Any]) -> dict[str, Any]:
            if region == "us-east-1":
                raise ConnectionError("bedrock-runtime VPC endpoint cut (T8)")
            return {"reply": "Resumed in standby", "conversationId": payload["conversationId"]}

        out = chat_bridge.invoke_with_cross_region_fallback(
            {"conversationId": "conv-t8", "utterance": "Yes, book it", "channel": "voice"},
            local_region="us-east-1",
            peer_region="us-west-2",
            local_endpoint="https://local",
            peer_endpoint="https://peer",
            invoker=flaky_invoker,
        )
        self.assertEqual(out["servingRegion"], "us-west-2")
        self.assertTrue(out["fallbackUsed"])
        self.assertEqual(out["conversationId"], "conv-t8")

    def test_memory_replicator_deduplicates_kinesis_ltm_records(self) -> None:
        os.environ["PEER_REGION"] = "us-west-2"
        os.environ["PEER_MEMORY_ID"] = "mem-usw2-1"
        written: list[tuple[str, str, dict[str, Any]]] = []

        rec_b64 = base64.b64encode(json.dumps({"memoryRecordId": "ltm-1", "fact": "Prefers king bed"}).encode()).decode()
        event = {
            "Records": [
                {"kinesis": {"sequenceNumber": "1", "data": rec_b64}},
                {"kinesis": {"sequenceNumber": "2", "data": rec_b64}},
            ]
        }
        res = memory_repl.lambda_handler(event, peer_writer=lambda r, m, d: written.append((r, m, d)))
        self.assertEqual(res["batchItemFailures"], [])
        self.assertEqual(res["replicated"], 1)
        self.assertEqual(len(written), 1)

    def test_agent_chat_local_demo_and_phase6_scenarios(self) -> None:
        demo = agent_chat.run_local_demo("conv-cli", "hotel-1", "g@example.com", confirm_quote=True)
        self.assertEqual(demo["step"], "booked")
        self.assertEqual(demo["result"]["idempotencyKey"], "conv-cli-qt-cli-001")

        # Dry-run defaults for T7, T8, T15, T16
        for rep in (t7.run_t7("qa"), t8.run_t8("qa"), t15.run_t15("qa"), t16.run_t16("qa")):
            self.assertTrue(rep.overall_passed)
            self.assertIn("DRY-RUN", rep.to_markdown())

        # Confirmed T7
        class FakeT7:
            def __init__(self) -> None:
                self.fault = "off"

            def set_bedrock_fault(self, value: str) -> None:
                self.fault = value

            def probe_concierge(self) -> dict[str, Any]:
                return {
                    "degraded": self.fault != "off",
                    "guardrailId": "gr-use1",
                    "knowledgeBaseId": "kb-use1",
                    "memoryId": "mem-use1",
                }

            def wait_for_bedrock_alarm_page(self) -> bool:
                return True

            def get_app_switch_state(self) -> str:
                return "ON"

            def get_latch_state(self) -> str:
                return "CLEAR"

        f7 = FakeT7()
        r7 = t7.run_t7("stage", confirm=True, backend=f7)
        self.assertTrue(r7.overall_passed)
        self.assertEqual(f7.fault, "off")

        # Confirmed T8
        class FakeT8:
            def __init__(self) -> None:
                self.vpce_restored = False

            def start_conversation_in_primary(self, _cid: str) -> dict[str, Any]:
                return {"quoteId": "qt-t8"}

            def cut_primary_agentcore_vpce(self) -> None:
                pass

            def restore_primary_agentcore_vpce(self) -> None:
                self.vpce_restored = True

            def resume_conversation_via_bridge(self, _cid: str) -> dict[str, Any]:
                return {"servingRegion": "us-west-2", "fallbackUsed": True, "memoryCaughtUp": True, "activeQuoteId": "qt-t8"}

        f8 = FakeT8()
        r8 = t8.run_t8("stage", confirm=True, backend=f8)
        self.assertTrue(r8.overall_passed)
        self.assertTrue(f8.vpce_restored)

        # Confirmed T15 (chat) & T16 (voice)
        class FakeConnect:
            def __init__(self) -> None:
                self.counts: dict[str, int] = {}

            def quote_in_primary(self, cid: str, _ch: str) -> dict[str, Any]:
                return {"quoteId": f"qt-{cid}"}

            def execute_switchover(self) -> dict[str, Any]:
                return {"status": "done", "durationSeconds": 30.0}

            def confirm_in_standby(self, cid: str, qid: str, _ch: str) -> dict[str, Any]:
                key = f"{cid}-{qid}"
                self.counts.setdefault(key, 1)
                return {"region": "us-west-2", "idempotencyKey": key, "memoryContinuity": True}

            def count_bookings_for_key(self, key: str) -> int:
                return self.counts.get(key, 0)

        self.assertTrue(t15.run_t15("stage", confirm=True, backend=FakeConnect()).overall_passed)
        self.assertTrue(t16.run_t16("stage", confirm=True, backend=FakeConnect()).overall_passed)


if __name__ == "__main__":
    unittest.main()
