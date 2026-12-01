package com.acme.hotel.booking;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.acme.hotel.common.model.HotelDtos.BookingEvent;
import com.acme.hotel.common.model.HotelDtos.BookingRequest;
import com.acme.hotel.common.model.HotelDtos.BookingResponse;
import com.acme.hotel.common.model.HotelDtos.QuoteResponse;
import com.acme.hotel.common.model.HotelDtos.TaxResponse;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.junit.jupiter.api.Test;
import org.springframework.web.server.ResponseStatusException;

class BookingSagaServiceTest {

    static class StubPorts implements QuoteClient, TaxClient, AvailabilityClient, StripeGateway, EventPublisher, HeartbeatSink {
        final List<String> holds = new ArrayList<>();
        final List<String> confirmedHolds = new ArrayList<>();
        final List<String> releasedHolds = new ArrayList<>();
        final List<String> captures = new ArrayList<>();
        final List<String> cancelledAuths = new ArrayList<>();
        final List<String> refunds = new ArrayList<>();
        final List<BookingEvent> events = new ArrayList<>();
        final Map<String, String> piStatus = new ConcurrentHashMap<>();
        boolean failCapture = false;

        @Override
        public QuoteResponse validateQuote(String quoteId, String hotelId) {
            return new QuoteResponse(quoteId, hotelId, "DELUXE", 2, 1, 40000L, 4800L, 44800L, "USD", false, Instant.now().plusSeconds(600));
        }

        @Override
        public TaxResponse priceTax(String hotelId, long subtotalCents, String currency) {
            return new TaxResponse(subtotalCents, 4800L, 44800L, 0.12);
        }

        @Override
        public void holdRooms(String bookingId, String hotelId, int rooms) {
            holds.add(bookingId);
        }

        @Override
        public void confirmHold(String bookingId) {
            confirmedHolds.add(bookingId);
        }

        @Override
        public void releaseHold(String bookingId) {
            releasedHolds.add(bookingId);
        }

        @Override
        public String getPaymentIntentStatus(String paymentIntentId) {
            return piStatus.getOrDefault(paymentIntentId, "requires_capture");
        }

        @Override
        public void capture(String paymentIntentId, String idempotencyKey) {
            if (failCapture) {
                throw new RuntimeException("Stripe capture network failure");
            }
            captures.add(paymentIntentId + ":" + idempotencyKey);
            piStatus.put(paymentIntentId, "succeeded");
        }

        @Override
        public void cancelAuthorization(String paymentIntentId) {
            cancelledAuths.add(paymentIntentId);
            piStatus.put(paymentIntentId, "canceled");
        }

        @Override
        public void refund(String paymentIntentId, String idempotencyKey) {
            refunds.add(paymentIntentId + ":" + idempotencyKey);
        }

        @Override
        public void publishConfirmed(BookingEvent event) {
            events.add(event);
        }

        @Override
        public void recordHeartbeat(String region, Instant timestamp) {}
    }

    @Test
    void idempotentReplayProducesZeroDuplicatesAndZeroDoubleCharges() {
        StubPorts ports = new StubPorts();
        BookingSagaService saga = new BookingSagaService(
                ports, ports, ports, ports, ports, ports,
                Clock.fixed(Instant.parse("2026-11-30T12:00:00Z"), ZoneOffset.UTC),
                "us-east-1", "primary", "local");

        BookingRequest req = new BookingRequest("qt-1", "hotel-1", "guest@example.com", 1, "pi_test_123");
        BookingResponse first = saga.createBooking("idem-key-1", req);
        BookingResponse replay = saga.createBooking("idem-key-1", req);

        assertThat(first.status()).isEqualTo("CONFIRMED");
        assertThat(replay.bookingId()).isEqualTo(first.bookingId());
        assertThat(ports.holds).hasSize(1);
        assertThat(ports.captures).containsExactly("pi_test_123:capture-" + first.bookingId());
        assertThat(ports.events).hasSize(1);

        // Cancel issues deterministic refund-<bookingId>
        BookingResponse cancelled = saga.cancelBooking(first.bookingId());
        assertThat(cancelled.status()).isEqualTo("CANCELLED");
        assertThat(ports.refunds).containsExactly("pi_test_123:refund-" + first.bookingId());
    }

    @Test
    void captureFailureCompensatesByReleasingHoldAndCancellingAuth() {
        StubPorts ports = new StubPorts();
        ports.failCapture = true;
        BookingSagaService saga = new BookingSagaService(
                ports, ports, ports, ports, ports, ports,
                Clock.fixed(Instant.parse("2026-11-30T12:00:00Z"), ZoneOffset.UTC),
                "us-west-2", "standby", "local");

        BookingRequest req = new BookingRequest("qt-2", "hotel-2", "guest@example.com", 1, "pi_fail_1");
        assertThatThrownBy(() -> saga.createBooking("idem-key-2", req))
                .isInstanceOf(RuntimeException.class);

        assertThat(ports.releasedHolds).hasSize(1);
        assertThat(ports.cancelledAuths).containsExactly("pi_fail_1");
        assertThat(ports.events).isEmpty();
    }

    @Test
    void declinedPaymentIntentNeverCreatesBooking() {
        StubPorts ports = new StubPorts();
        ports.piStatus.put("pi_declined", "requires_payment_method");
        BookingSagaService saga = new BookingSagaService(
                ports, ports, ports, ports, ports, ports,
                Clock.fixed(Instant.parse("2026-11-30T12:00:00Z"), ZoneOffset.UTC),
                "us-east-1", "primary", "local");

        BookingRequest req = new BookingRequest("qt-3", "hotel-1", "guest@example.com", 1, "pi_declined");
        assertThatThrownBy(() -> saga.createBooking("idem-key-3", req))
                .isInstanceOf(ResponseStatusException.class);
        assertThat(ports.holds).isEmpty();
        assertThat(ports.captures).isEmpty();
    }

    @Test
    void stuckPendingAndAbandonedAuthSweepsReconcileCleanly() {
        StubPorts ports = new StubPorts();
        Instant now = Instant.parse("2026-11-30T12:00:00Z");
        ports.piStatus.put("pi_captured", "succeeded");
        ports.piStatus.put("pi_uncaptured", "requires_capture");

        BookingSagaService saga = new BookingSagaService(
                ports, ports, ports, ports, ports, ports,
                Clock.fixed(now, ZoneOffset.UTC),
                "us-east-1", "primary", "local");

        saga.seedPendingForTest(new BookingResponse(
                "bk-old-captured", "ik-1", "qt-1", "hotel-1", "a@b.com", "PENDING",
                10000L, "USD", "pi_captured", "capture-bk-old-captured", "us-east-1",
                now.minus(Duration.ofMinutes(20))));
        saga.seedPendingForTest(new BookingResponse(
                "bk-old-uncaptured", "ik-2", "qt-2", "hotel-1", "b@b.com", "PENDING",
                10000L, "USD", "pi_uncaptured", "capture-bk-old-uncaptured", "us-east-1",
                now.minus(Duration.ofMinutes(20))));
        saga.trackAuthorization("pi_abandoned", now.minus(Duration.ofMinutes(45)));

        List<BookingResponse> reconciled = saga.sweepStuckPending();
        assertThat(reconciled).hasSize(2);
        assertThat(saga.getBooking("bk-old-captured").orElseThrow().status()).isEqualTo("CONFIRMED");
        assertThat(saga.getBooking("bk-old-uncaptured").orElseThrow().status()).isEqualTo("FAILED");

        List<String> abandoned = saga.sweepAbandonedAuthorizations();
        assertThat(abandoned).containsExactly("pi_abandoned");
        assertThat(ports.cancelledAuths).contains("pi_abandoned", "pi_uncaptured");
    }
}
