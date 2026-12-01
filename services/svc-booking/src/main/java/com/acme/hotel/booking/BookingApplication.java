package com.acme.hotel.booking;

import com.acme.hotel.common.model.HotelDtos.BookingEvent;
import com.acme.hotel.common.model.HotelDtos.BookingRequest;
import com.acme.hotel.common.model.HotelDtos.BookingResponse;
import com.acme.hotel.common.model.HotelDtos.QuoteResponse;
import com.acme.hotel.common.model.HotelDtos.TaxResponse;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.http.HttpStatus;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@SpringBootApplication(scanBasePackages = {"com.acme.hotel.booking", "com.acme.hotel.common"})
@EnableScheduling
public class BookingApplication {
    public static void main(String[] args) {
        SpringApplication.run(BookingApplication.class, args);
    }
}

interface QuoteClient {
    QuoteResponse validateQuote(String quoteId, String hotelId);
}

interface TaxClient {
    TaxResponse priceTax(String hotelId, long subtotalCents, String currency);
}

interface AvailabilityClient {
    void holdRooms(String bookingId, String hotelId, int rooms);
    void confirmHold(String bookingId);
    void releaseHold(String bookingId);
}

/** Stripe manual-capture payment gateway port (Section 1.6 & 4.1). */
interface StripeGateway {
    String getPaymentIntentStatus(String paymentIntentId);
    void capture(String paymentIntentId, String idempotencyKey);
    void cancelAuthorization(String paymentIntentId);
    void refund(String paymentIntentId, String idempotencyKey);
}

interface EventPublisher {
    void publishConfirmed(BookingEvent event);
}

interface HeartbeatSink {
    void recordHeartbeat(String region, Instant timestamp);
}

@Component
class DefaultBookingPorts implements QuoteClient, TaxClient, AvailabilityClient, StripeGateway, EventPublisher, HeartbeatSink {
    private static final Logger LOG = LoggerFactory.getLogger(DefaultBookingPorts.class);

    @Override
    public QuoteResponse validateQuote(String quoteId, String hotelId) {
        return new QuoteResponse(quoteId, hotelId, "DELUXE", 2, 1, 44000L, 5280L, 49280L, "USD", false, Instant.now().plusSeconds(1800));
    }

    @Override
    public TaxResponse priceTax(String hotelId, long subtotalCents, String currency) {
        long tax = Math.round(subtotalCents * 0.12);
        return new TaxResponse(subtotalCents, tax, subtotalCents + tax, 0.12);
    }

    @Override
    public void holdRooms(String bookingId, String hotelId, int rooms) {}

    @Override
    public void confirmHold(String bookingId) {}

    @Override
    public void releaseHold(String bookingId) {}

    @Override
    public String getPaymentIntentStatus(String paymentIntentId) {
        return "requires_capture";
    }

    @Override
    public void capture(String paymentIntentId, String idempotencyKey) {}

    @Override
    public void cancelAuthorization(String paymentIntentId) {}

    @Override
    public void refund(String paymentIntentId, String idempotencyKey) {}

    @Override
    public void publishConfirmed(BookingEvent event) {
        LOG.info("Published BookingConfirmed eventId={} bookingId={}", event.eventId(), event.bookingId());
    }

    @Override
    public void recordHeartbeat(String region, Instant timestamp) {
        LOG.debug("booking.heartbeat written region={} at={}", region, timestamp);
    }
}

/**
 * 5-step Booking Saga with zero duplicates and zero double charges (Section 1.6 & 4.1):
 *   1. Prepare (validate quote, price tax, verify Stripe requires_capture, insert PENDING with unique Idempotency-Key & payment_intent_id)
 *   2. Hold rooms (hold ID = booking ID)
 *   3. Confirm hold
 *   4. Capture Stripe authorization (`capture-<bookingId>`)
 *   5. Mark CONFIRMED & publish BookingConfirmed to Kafka & SNS
 */
@Service
class BookingSagaService {
    private static final Logger LOG = LoggerFactory.getLogger(BookingSagaService.class);

    private final QuoteClient quoteClient;
    private final TaxClient taxClient;
    private final AvailabilityClient availabilityClient;
    private final StripeGateway stripeGateway;
    private final EventPublisher eventPublisher;
    private final HeartbeatSink heartbeatSink;
    private final Clock clock;
    private final String region;
    private final String regionRole;
    private final String sagaEngine;

    private final Map<String, BookingResponse> byBookingId = new ConcurrentHashMap<>();
    private final Map<String, String> bookingIdByIdempotencyKey = new ConcurrentHashMap<>();
    private final Map<String, String> bookingIdByPaymentIntent = new ConcurrentHashMap<>();
    private final Map<String, Instant> authorizedIntents = new ConcurrentHashMap<>();

    BookingSagaService(
            QuoteClient quoteClient,
            TaxClient taxClient,
            AvailabilityClient availabilityClient,
            StripeGateway stripeGateway,
            EventPublisher eventPublisher,
            HeartbeatSink heartbeatSink,
            @Value("${AWS_REGION:us-east-1}") String region,
            @Value("${REGION_ROLE:primary}") String regionRole,
            @Value("${BOOKING_SAGA_ENGINE:local}") String sagaEngine) {
        this(quoteClient, taxClient, availabilityClient, stripeGateway, eventPublisher, heartbeatSink,
                Clock.systemUTC(), region, regionRole, sagaEngine);
    }

    BookingSagaService(
            QuoteClient quoteClient,
            TaxClient taxClient,
            AvailabilityClient availabilityClient,
            StripeGateway stripeGateway,
            EventPublisher eventPublisher,
            HeartbeatSink heartbeatSink,
            Clock clock,
            String region,
            String regionRole,
            String sagaEngine) {
        this.quoteClient = quoteClient;
        this.taxClient = taxClient;
        this.availabilityClient = availabilityClient;
        this.stripeGateway = stripeGateway;
        this.eventPublisher = eventPublisher;
        this.heartbeatSink = heartbeatSink;
        this.clock = clock;
        this.region = region;
        this.regionRole = regionRole;
        this.sagaEngine = sagaEngine;
    }

    public synchronized BookingResponse createBooking(String idempotencyKey, BookingRequest req) {
        if (idempotencyKey == null || idempotencyKey.isBlank()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Idempotency-Key header is required");
        }

        // Strict idempotency: returning existing non-FAILED booking prevents duplicate bookings & double charges.
        // Matches Temporal ALLOW_DUPLICATE_FAILED_ONLY reuse semantics when a prior attempt FAILED.
        String existingId = bookingIdByIdempotencyKey.get(idempotencyKey);
        if (existingId != null) {
            BookingResponse existing = byBookingId.get(existingId);
            if (existing != null && !"FAILED".equals(existing.status())) {
                return existing;
            }
        }

        // Enforce unique payment_intent_id across all bookings.
        if (req.paymentIntentId() != null && !req.paymentIntentId().isBlank()) {
            if (bookingIdByPaymentIntent.containsKey(req.paymentIntentId())) {
                throw new ResponseStatusException(HttpStatus.CONFLICT, "payment_intent_id already bound to a booking");
            }
            String piStatus = stripeGateway.getPaymentIntentStatus(req.paymentIntentId());
            if (!"requires_capture".equals(piStatus)) {
                throw new ResponseStatusException(
                        HttpStatus.PAYMENT_REQUIRED, "PaymentIntent must be in requires_capture state (got " + piStatus + ")");
            }
        }

        // Step 1: Prepare (validate quote, price tax, persist PENDING)
        QuoteResponse quote = quoteClient.validateQuote(req.quoteId(), req.hotelId());
        TaxResponse tax = taxClient.priceTax(req.hotelId(), quote.subtotalCents(), quote.currency());
        String bookingId = "bk-" + UUID.randomUUID();
        String captureKey = "capture-" + bookingId;
        Instant now = clock.instant();

        BookingResponse pending = new BookingResponse(
                bookingId,
                idempotencyKey,
                quote.quoteId(),
                req.hotelId(),
                req.guestEmail(),
                "PENDING",
                tax.totalCents(),
                quote.currency(),
                req.paymentIntentId(),
                req.paymentIntentId() != null ? captureKey : null,
                region,
                now);
        byBookingId.put(bookingId, pending);
        bookingIdByIdempotencyKey.put(idempotencyKey, bookingId);
        if (req.paymentIntentId() != null && !req.paymentIntentId().isBlank()) {
            bookingIdByPaymentIntent.put(req.paymentIntentId(), bookingId);
        }

        boolean holdCreated = false;
        try {
            // Step 2: Hold rooms (hold ID = booking ID)
            availabilityClient.holdRooms(bookingId, req.hotelId(), Math.max(1, req.rooms()));
            holdCreated = true;

            // Step 3: Confirm hold
            availabilityClient.confirmHold(bookingId);

            // Step 4: Capture card authorization with deterministic idempotency key capture-<bookingId>
            if (req.paymentIntentId() != null && !req.paymentIntentId().isBlank()) {
                stripeGateway.capture(req.paymentIntentId(), captureKey);
            }

            // Step 5: Mark CONFIRMED & publish BookingConfirmed
            BookingResponse confirmed = withStatus(pending, "CONFIRMED");
            byBookingId.put(bookingId, confirmed);
            eventPublisher.publishConfirmed(new BookingEvent(
                    "evt-" + bookingId,
                    "BookingConfirmed",
                    bookingId,
                    req.hotelId(),
                    req.guestEmail(),
                    confirmed.totalCents(),
                    confirmed.currency(),
                    region,
                    clock.instant()));
            return confirmed;
        } catch (RuntimeException ex) {
            // Compensation: release room hold & cancel uncaptured payment authorization
            LOG.warn("Booking saga failed for bookingId={}; executing compensations: {}", bookingId, ex.getMessage());
            if (holdCreated) {
                try {
                    availabilityClient.releaseHold(bookingId);
                } catch (RuntimeException ignored) {
                }
            }
            if (req.paymentIntentId() != null && !req.paymentIntentId().isBlank()) {
                try {
                    stripeGateway.cancelAuthorization(req.paymentIntentId());
                } catch (RuntimeException ignored) {
                }
            }
            BookingResponse failed = withStatus(pending, "FAILED");
            byBookingId.put(bookingId, failed);
            throw ex;
        }
    }

    public BookingResponse cancelBooking(String bookingId) {
        BookingResponse existing = byBookingId.get(bookingId);
        if (existing == null) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND, "Booking not found");
        }
        if ("CANCELLED".equals(existing.status())) {
            return existing;
        }
        availabilityClient.releaseHold(bookingId);
        if (existing.paymentIntentId() != null && !existing.paymentIntentId().isBlank()) {
            stripeGateway.refund(existing.paymentIntentId(), "refund-" + bookingId);
        }
        BookingResponse cancelled = withStatus(existing, "CANCELLED");
        byBookingId.put(bookingId, cancelled);
        return cancelled;
    }

    public Optional<BookingResponse> getBooking(String bookingId) {
        return Optional.ofNullable(byBookingId.get(bookingId));
    }

    /** 15-minute stuck-PENDING reconciliation sweep (Section 4.1). */
    public List<BookingResponse> sweepStuckPending() {
        Instant cutoff = clock.instant().minus(Duration.ofMinutes(15));
        List<BookingResponse> reconciled = new ArrayList<>();
        for (BookingResponse b : List.copyOf(byBookingId.values())) {
            if (!"PENDING".equals(b.status()) || b.createdAt().isAfter(cutoff)) {
                continue;
            }
            boolean captured = b.paymentIntentId() != null
                    && "succeeded".equals(stripeGateway.getPaymentIntentStatus(b.paymentIntentId()));
            BookingResponse updated;
            if (captured) {
                availabilityClient.confirmHold(b.bookingId());
                updated = withStatus(b, "CONFIRMED");
                eventPublisher.publishConfirmed(new BookingEvent(
                        "evt-" + b.bookingId(),
                        "BookingConfirmed",
                        b.bookingId(),
                        b.hotelId(),
                        b.guestEmail(),
                        b.totalCents(),
                        b.currency(),
                        region,
                        clock.instant()));
            } else {
                availabilityClient.releaseHold(b.bookingId());
                if (b.paymentIntentId() != null) {
                    stripeGateway.cancelAuthorization(b.paymentIntentId());
                }
                updated = withStatus(b, "FAILED");
            }
            byBookingId.put(b.bookingId(), updated);
            reconciled.add(updated);
        }
        return reconciled;
    }

    /** Tracks standalone card authorizations for the 30-min abandoned-auth release sweep. */
    public void trackAuthorization(String paymentIntentId, Instant authorizedAt) {
        authorizedIntents.put(paymentIntentId, authorizedAt);
    }

    /** 30-minute abandoned authorization release sweep (Section 4.1). */
    public List<String> sweepAbandonedAuthorizations() {
        Instant cutoff = clock.instant().minus(Duration.ofMinutes(30));
        List<String> released = new ArrayList<>();
        for (Map.Entry<String, Instant> entry : List.copyOf(authorizedIntents.entrySet())) {
            String piId = entry.getKey();
            if (entry.getValue().isAfter(cutoff)) {
                continue;
            }
            if (!bookingIdByPaymentIntent.containsKey(piId)) {
                stripeGateway.cancelAuthorization(piId);
                authorizedIntents.remove(piId);
                released.add(piId);
            }
        }
        return released;
    }

    /** Inserts a stuck PENDING record for unit tests. */
    void seedPendingForTest(BookingResponse pending) {
        byBookingId.put(pending.bookingId(), pending);
        bookingIdByIdempotencyKey.put(pending.idempotencyKey(), pending.bookingId());
        if (pending.paymentIntentId() != null) {
            bookingIdByPaymentIntent.put(pending.paymentIntentId(), pending.bookingId());
        }
    }

    /** Writes booking.heartbeat row every 10s in primary Region (Section 4.1 & S3 canary). */
    @Scheduled(fixedDelay = 10_000)
    public void writeHeartbeat() {
        if ("primary".equalsIgnoreCase(regionRole)) {
            heartbeatSink.recordHeartbeat(region, clock.instant());
        }
    }

    public String getSagaEngine() {
        return sagaEngine;
    }

    private static BookingResponse withStatus(BookingResponse b, String status) {
        return new BookingResponse(
                b.bookingId(), b.idempotencyKey(), b.quoteId(), b.hotelId(), b.guestEmail(),
                status, b.totalCents(), b.currency(), b.paymentIntentId(), b.captureIdempotencyKey(),
                b.region(), b.createdAt());
    }
}

@RestController
@RequestMapping("/api/bookings")
class BookingController {
    private final BookingSagaService saga;
    private final TemporalBookingSagaEngine temporalEngine;

    BookingController(BookingSagaService saga, TemporalBookingSagaEngine temporalEngine) {
        this.saga = saga;
        this.temporalEngine = temporalEngine;
    }

    @PostMapping
    public org.springframework.http.ResponseEntity<BookingResponse> create(
            @RequestHeader(value = "Idempotency-Key", required = false) String idempotencyKey,
            @RequestBody BookingRequest req) {
        BookingResponse resp = "temporal".equalsIgnoreCase(saga.getSagaEngine())
                ? temporalEngine.executeWithBoundedWait(idempotencyKey, req)
                : saga.createBooking(idempotencyKey, req);
        HttpStatus status = "PENDING".equals(resp.status()) ? HttpStatus.ACCEPTED : HttpStatus.OK;
        return org.springframework.http.ResponseEntity.status(status).body(resp);
    }

    @GetMapping("/{bookingId}")
    public BookingResponse get(@PathVariable String bookingId) {
        return saga.getBooking(bookingId)
                .orElseThrow(() -> new ResponseStatusException(HttpStatus.NOT_FOUND, "Booking not found"));
    }

    @PostMapping("/{bookingId}/cancel")
    public BookingResponse cancel(@PathVariable String bookingId) {
        return saga.cancelBooking(bookingId);
    }
}
