"""ARM64 Amazon Nova Micro Booking Agent Runtime (PROMPT.md Section 4.4 & T8/T15/T16).

Enforces two non-negotiable transactional guardrails in CODE (not merely in the prompt):
  1. Explicit Quote Confirmation: `confirm_and_book()` refuses to invoke the `create_booking`
     MCP tool unless `user_confirmed=True` AND the confirmed `quote_id` matches the active
     quoted offer stored in conversation memory.
  2. Deterministic Idempotency Key: always constructs `Idempotency-Key = <conversationId>-<quoteId>`
     in code so chat/voice retries or cross-Region failovers produce at most ONE booking.

Memory continuity:
  - Short-term memory performs best-effort dual-Region writes (local + peer AgentCore Memory)
    with read-time catch-up whenever a conversation resumes in standby (T8/T15/T16).
"""

from __future__ import annotations

import dataclasses
import datetime as dt
import os
from typing import Any, Protocol


MODEL_ID = "us.amazon.nova-micro-v1:0"


@dataclasses.dataclass
class ConversationTurn:
    role: str
    content: str
    timestamp: str
    region: str


@dataclasses.dataclass
class ConversationState:
    conversation_id: str
    turns: list[ConversationTurn] = dataclasses.field(default_factory=list)
    active_quote_id: str | None = None
    active_quote: dict[str, Any] | None = None
    confirmed_booking_id: str | None = None


class MemoryStore(Protocol):
    def load(self, conversation_id: str) -> ConversationState | None: ...
    def save(self, state: ConversationState) -> None: ...


class ToolGateway(Protocol):
    def invoke_tool(self, tool_name: str, payload: dict[str, Any], idempotency_key: str | None = None) -> dict[str, Any]: ...


class InMemoryStore:
    def __init__(self, region: str) -> None:
        self.region = region
        self._data: dict[str, ConversationState] = {}

    def load(self, conversation_id: str) -> ConversationState | None:
        return self._data.get(conversation_id)

    def save(self, state: ConversationState) -> None:
        self._data[state.conversation_id] = dataclasses.replace(
            state,
            turns=list(state.turns),
            active_quote=dict(state.active_quote) if state.active_quote else None,
        )


class DualRegionMemoryClient:
    """Dual-Region AgentCore short-term memory with read-time catch-up (Section 4.1 & T8)."""

    def __init__(self, local_store: MemoryStore, peer_store: MemoryStore | None = None) -> None:
        self._local = local_store
        self._peer = peer_store

    def load_with_catchup(self, conversation_id: str) -> ConversationState:
        local_state = self._safe_load(self._local, conversation_id)
        peer_state = self._safe_load(self._peer, conversation_id) if self._peer else None

        if local_state is None and peer_state is None:
            return ConversationState(conversation_id=conversation_id)
        if local_state is None and peer_state is not None:
            self._safe_save(self._local, peer_state)
            return peer_state
        assert local_state is not None
        if peer_state is None:
            return local_state

        # Read-time catch-up: merge whichever side has newer turns / quote / booking state.
        if len(peer_state.turns) > len(local_state.turns) or (
            local_state.active_quote_id is None and peer_state.active_quote_id is not None
        ):
            merged = ConversationState(
                conversation_id=conversation_id,
                turns=list(peer_state.turns),
                active_quote_id=peer_state.active_quote_id or local_state.active_quote_id,
                active_quote=peer_state.active_quote or local_state.active_quote,
                confirmed_booking_id=peer_state.confirmed_booking_id or local_state.confirmed_booking_id,
            )
            self._safe_save(self._local, merged)
            return merged
        return local_state

    def save_dual(self, state: ConversationState) -> dict[str, bool]:
        local_ok = self._safe_save(self._local, state)
        peer_ok = self._safe_save(self._peer, state) if self._peer else False
        return {"local": local_ok, "peer": peer_ok}

    @staticmethod
    def _safe_load(store: MemoryStore, cid: str) -> ConversationState | None:
        try:
            return store.load(cid)
        except Exception:
            return None

    @staticmethod
    def _safe_save(store: MemoryStore, state: ConversationState) -> bool:
        try:
            store.save(state)
            return True
        except Exception:
            return False


class BookingAgentRuntime:
    """Nova Micro booking agent enforcing explicit quote confirmation and deterministic idempotency."""

    def __init__(
        self,
        region: str,
        memory: DualRegionMemoryClient,
        gateway: ToolGateway,
        model_id: str = MODEL_ID,
    ) -> None:
        self.region = region
        self.memory = memory
        self.gateway = gateway
        self.model_id = model_id

    @staticmethod
    def idempotency_key_for(conversation_id: str, quote_id: str) -> str:
        """Section 4.4 mandatory code-enforced key: `<conversation>-<quoteId>`."""
        return f"{conversation_id}-{quote_id}"

    def quote_stay(
        self,
        conversation_id: str,
        hotel_id: str,
        room_type: str = "DELUXE",
        nights: int = 2,
        rooms: int = 1,
    ) -> dict[str, Any]:
        state = self.memory.load_with_catchup(conversation_id)
        now = dt.datetime.now(dt.timezone.utc).isoformat()
        state.turns.append(
            ConversationTurn("user", f"Quote {rooms}x {room_type} at {hotel_id} for {nights} nights", now, self.region)
        )

        quote = self.gateway.invoke_tool(
            "create_quote",
            {"hotelId": hotel_id, "roomType": room_type, "nights": nights, "rooms": rooms, "currency": "USD"},
        )
        state.active_quote_id = str(quote["quoteId"])
        state.active_quote = dict(quote)
        state.turns.append(
            ConversationTurn(
                "assistant",
                f"Quoted {state.active_quote_id} (${quote.get('totalCents', 0) / 100:.2f}). Please confirm to book.",
                now,
                self.region,
            )
        )
        self.memory.save_dual(state)
        return {
            "region": self.region,
            "modelId": self.model_id,
            "conversationId": conversation_id,
            "quote": quote,
            "requiresExplicitConfirmation": True,
        }

    def confirm_and_book(
        self,
        conversation_id: str,
        quote_id: str,
        guest_email: str,
        *,
        user_confirmed: bool,
        payment_intent_id: str | None = None,
    ) -> dict[str, Any]:
        if not user_confirmed:
            raise PermissionError("Explicit guest quote confirmation is required before booking.")

        state = self.memory.load_with_catchup(conversation_id)
        if state.active_quote_id != quote_id or state.active_quote is None:
            raise ValueError(
                f"Quote mismatch: cannot book quote '{quote_id}' without matching active quote '{state.active_quote_id}'."
            )

        idem_key = self.idempotency_key_for(conversation_id, quote_id)
        booking = self.gateway.invoke_tool(
            "create_booking",
            {
                "quoteId": quote_id,
                "hotelId": state.active_quote["hotelId"],
                "guestEmail": guest_email,
                "rooms": state.active_quote.get("rooms", 1),
                "paymentIntentId": payment_intent_id,
            },
            idempotency_key=idem_key,
        )
        now = dt.datetime.now(dt.timezone.utc).isoformat()
        state.confirmed_booking_id = str(booking["bookingId"])
        state.turns.append(
            ConversationTurn("assistant", f"Confirmed booking {state.confirmed_booking_id}", now, self.region)
        )
        self.memory.save_dual(state)
        return {
            "region": self.region,
            "conversationId": conversation_id,
            "idempotencyKey": idem_key,
            "booking": booking,
        }


if __name__ == "__main__":  # pragma: no cover
    print(f"BookingAgentRuntime ready (model={MODEL_ID}, region={os.environ.get('AWS_REGION', 'us-east-1')})")
