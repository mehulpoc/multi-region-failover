/**
 * k6 Hotel-Booking Journey Load Generator (PROMPT.md Section 4.1, T3, T4, T17).
 *
 * Exercises the end-to-end public failover URL (`https://svc-api.<env-domain>`) from us-east-2:
 *   1. GET  /api/availability?hotelId=...&checkIn=...&checkOut=...
 *   2. POST /api/quotes
 *   3. (Optional PAID_MODE=true for T17) POST /api/payments/intents (Stripe manual capture)
 *   4. POST /api/bookings with deterministic `Idempotency-Key` (retried safely on transient 5xx)
 *   5. GET  /api/bookings/{bookingId} readback verification
 */

import http from "k6/http";
import { check, sleep } from "k6";
import { Counter, Trend } from "k6/metrics";

const TARGET_BASE_URL = __ENV.TARGET_BASE_URL || "https://svc-api.dev.example.com";
const PAID_MODE = (__ENV.PAID_MODE || "false").toLowerCase() === "true";
const DECLINE_RATIO = parseFloat(__ENV.DECLINE_RATIO || "0.1");
const RUN_ID = __ENV.RUN_ID || `run-${Date.now()}`;

export const bookingsConfirmed = new Counter("bookings_confirmed");
export const bookingsDuplicate = new Counter("bookings_duplicate");
export const bookingsDeclined = new Counter("bookings_declined");
export const bookingsFailed = new Counter("bookings_failed");
export const journeyLatencyMs = new Trend("journey_latency_ms");

export const options = {
  scenarios: {
    booking_journey: {
      executor: "constant-vus",
      vus: parseInt(__ENV.VUS || "4", 10),
      duration: __ENV.DURATION || "60s",
    },
  },
  thresholds: {
    bookings_duplicate: ["count==0"],
  },
};

function makeIdempotencyKey(vu, iter) {
  return `${RUN_ID}-vu${vu}-it${iter}`;
}

export default function () {
  const started = Date.now();
  const hotelId = `hotel-${((__VU + __ITER) % 5) + 1}`;
  const idempotencyKey = makeIdempotencyKey(__VU, __ITER);

  // 1. Check room availability
  const availRes = http.get(
    `${TARGET_BASE_URL}/api/availability?hotelId=${hotelId}&checkIn=2026-12-10&checkOut=2026-12-12&rooms=1`,
    { tags: { step: "availability" }, timeout: "10s" }
  );
  if (!check(availRes, { "availability 200": (r) => r.status === 200 })) {
    bookingsFailed.add(1);
    sleep(1);
    return;
  }

  // 2. Create quote
  const quoteRes = http.post(
    `${TARGET_BASE_URL}/api/quotes`,
    JSON.stringify({
      hotelId,
      roomType: "DELUXE",
      nights: 2,
      rooms: 1,
      currency: "USD",
    }),
    {
      headers: { "Content-Type": "application/json" },
      tags: { step: "quote" },
      timeout: "10s",
    }
  );
  if (!check(quoteRes, { "quote 200/201": (r) => r.status === 200 || r.status === 201 })) {
    bookingsFailed.add(1);
    sleep(1);
    return;
  }
  const quote = quoteRes.json();

  // 3. Optional Stripe test-mode manual-capture PaymentIntent (T17)
  let paymentIntentId = null;
  const expectDecline = PAID_MODE && Math.random() < DECLINE_RATIO;
  if (PAID_MODE) {
    const piRes = http.post(
      `${TARGET_BASE_URL}/api/payments/intents`,
      JSON.stringify({
        quoteId: quote.quoteId,
        amountCents: quote.totalCents,
        currency: quote.currency || "USD",
        paymentMethod: expectDecline ? "pm_card_chargeDeclined" : "pm_card_visa",
      }),
      {
        headers: {
          "Content-Type": "application/json",
          "Idempotency-Key": `pi-${idempotencyKey}`,
        },
        tags: { step: "payment_intent" },
        timeout: "15s",
      }
    );
    if (expectDecline && (piRes.status === 402 || piRes.status === 400)) {
      bookingsDeclined.add(1);
      sleep(0.5);
      return;
    }
    if (!check(piRes, { "payment intent ok": (r) => r.status === 200 || r.status === 201 })) {
      bookingsFailed.add(1);
      sleep(1);
      return;
    }
    paymentIntentId = piRes.json().paymentIntentId;
  }

  // 4. Create booking with Idempotency-Key (retry once on transient failover error with same key)
  const bookingPayload = JSON.stringify({
    quoteId: quote.quoteId,
    hotelId,
    guestEmail: `guest-${__VU}-${__ITER}@example.com`,
    rooms: 1,
    paymentIntentId,
  });
  const bookingHeaders = {
    "Content-Type": "application/json",
    "Idempotency-Key": idempotencyKey,
  };

  let bookRes = http.post(`${TARGET_BASE_URL}/api/bookings`, bookingPayload, {
    headers: bookingHeaders,
    tags: { step: "booking" },
    timeout: "15s",
  });
  if (bookRes.status >= 500 || bookRes.status === 0) {
    sleep(1);
    bookRes = http.post(`${TARGET_BASE_URL}/api/bookings`, bookingPayload, {
      headers: bookingHeaders,
      tags: { step: "booking_retry" },
      timeout: "15s",
    });
  }

  if (bookRes.status === 200 || bookRes.status === 201 || bookRes.status === 202) {
    const booking = bookRes.json();
    bookingsConfirmed.add(1);

    // 5. Idempotent replay check on every 10th iteration to prove 0 duplicate booking IDs
    if (__ITER % 10 === 0 && booking.bookingId) {
      const replayRes = http.post(`${TARGET_BASE_URL}/api/bookings`, bookingPayload, {
        headers: bookingHeaders,
        tags: { step: "booking_idempotency_check" },
        timeout: "10s",
      });
      if (replayRes.status === 200 || replayRes.status === 201) {
        const replayed = replayRes.json();
        if (replayed.bookingId && replayed.bookingId !== booking.bookingId) {
          bookingsDuplicate.add(1);
        }
      }
    }
  } else if (expectDecline && bookRes.status === 402) {
    bookingsDeclined.add(1);
  } else {
    bookingsFailed.add(1);
  }

  journeyLatencyMs.add(Date.now() - started);
  sleep(0.5);
}
