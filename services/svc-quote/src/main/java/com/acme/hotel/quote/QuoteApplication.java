package com.acme.hotel.quote;

import com.acme.hotel.common.model.HotelDtos.QuoteRequest;
import com.acme.hotel.common.model.HotelDtos.QuoteResponse;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@SpringBootApplication(scanBasePackages = {"com.acme.hotel.quote", "com.acme.hotel.common"})
public class QuoteApplication {
    public static void main(String[] args) {
        SpringApplication.run(QuoteApplication.class, args);
    }
}

/**
 * ElastiCache Global Datastore port (Section 4.1 & T14):
 * silently skips writes during secondary READONLY state and falls back to Aurora on cache errors.
 */
interface QuoteCachePort {
    Optional<QuoteResponse> get(String quoteId);
    void put(String quoteId, QuoteResponse quote);
}

@Component
class InMemoryQuoteCache implements QuoteCachePort {
    private final Map<String, QuoteResponse> store = new ConcurrentHashMap<>();

    @Override
    public Optional<QuoteResponse> get(String quoteId) {
        return Optional.ofNullable(store.get(quoteId));
    }

    @Override
    public void put(String quoteId, QuoteResponse quote) {
        store.put(quoteId, quote);
    }
}

@Service
class QuoteService {
    private static final Logger LOG = LoggerFactory.getLogger(QuoteService.class);
    private final Map<String, QuoteResponse> auroraStore = new ConcurrentHashMap<>();
    private final QuoteCachePort cache;

    QuoteService(QuoteCachePort cache) {
        this.cache = cache;
    }

    public QuoteResponse createQuote(QuoteRequest req) {
        long ratePerNight = switch (req.roomType() == null ? "STANDARD" : req.roomType().toUpperCase()) {
            case "SUITE" -> 35000L;
            case "DELUXE" -> 22000L;
            default -> 15000L;
        };
        int nights = Math.max(1, req.nights());
        int rooms = Math.max(1, req.rooms());
        long subtotal = ratePerNight * nights * rooms;
        long tax = Math.round(subtotal * 0.12);
        String quoteId = "qt-" + UUID.randomUUID();
        QuoteResponse quote =
                new QuoteResponse(
                        quoteId,
                        req.hotelId(),
                        req.roomType() == null ? "STANDARD" : req.roomType(),
                        nights,
                        rooms,
                        subtotal,
                        tax,
                        subtotal + tax,
                        req.currency() == null ? "USD" : req.currency(),
                        false,
                        Instant.now().plus(30, ChronoUnit.MINUTES));
        auroraStore.put(quoteId, quote);
        try {
            cache.put(quoteId, quote);
        } catch (RuntimeException ex) {
            // Section 4.1 & T14: Silently skip cache writes when ElastiCache secondary is READONLY.
            LOG.warn("Skipping quote cache write (secondary READONLY or unavailable): {}", ex.getMessage());
        }
        return quote;
    }

    public QuoteResponse getQuote(String quoteId) {
        try {
            Optional<QuoteResponse> cached = cache.get(quoteId);
            if (cached.isPresent()) {
                QuoteResponse q = cached.get();
                return new QuoteResponse(
                        q.quoteId(), q.hotelId(), q.roomType(), q.nights(), q.rooms(),
                        q.subtotalCents(), q.taxCents(), q.totalCents(), q.currency(), true, q.expiresAt());
            }
        } catch (RuntimeException ex) {
            // Section 4.1 & T14: Fall back to Aurora seamlessly on any cache error.
            LOG.warn("Quote cache read failed; falling back to Aurora: {}", ex.getMessage());
        }
        QuoteResponse fromDb = auroraStore.get(quoteId);
        if (fromDb == null) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND, "Quote not found");
        }
        return fromDb;
    }
}

@RestController
@RequestMapping("/api/quotes")
class QuoteController {
    private final QuoteService service;

    QuoteController(QuoteService service) {
        this.service = service;
    }

    @PostMapping
    public QuoteResponse create(@RequestBody QuoteRequest req) {
        return service.createQuote(req);
    }

    @GetMapping("/{quoteId}")
    public QuoteResponse get(@PathVariable String quoteId) {
        return service.getQuote(quoteId);
    }
}
