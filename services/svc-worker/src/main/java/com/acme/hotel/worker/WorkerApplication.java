package com.acme.hotel.worker;

import com.acme.hotel.common.model.HotelDtos.BookingEvent;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.BooleanSupplier;
import java.util.function.Consumer;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@SpringBootApplication(scanBasePackages = {"com.acme.hotel.worker", "com.acme.hotel.common"})
public class WorkerApplication {
    public static void main(String[] args) {
        SpringApplication.run(WorkerApplication.class, args);
    }
}

/** S3 conditional-put (`If-None-Match: *`) notice ledger shared with notices Lambda (Section 1.6 & T6). */
interface ConditionalNoticeLedger {
    boolean tryClaim(String eventId);
}

@Service
class WorkerCoordinator {
    private final String region;
    private final String consumerGroup;
    private final Map<String, BookingEvent> openSearchIndex = new ConcurrentHashMap<>();
    private final Set<String> deliveredNotices = ConcurrentHashMap.newKeySet();

    WorkerCoordinator(@Value("${AWS_REGION:us-east-1}") String region) {
        this.region = region;
        // Mandatory Constraint #6: distinct Kafka consumer group per Region.
        this.consumerGroup = "svc-worker-" + region;
    }

    public String getConsumerGroup() {
        return consumerGroup;
    }

    /** Idempotently indexes a booking into regional OpenSearch keyed by bookingId. */
    public void indexBooking(BookingEvent event) {
        openSearchIndex.put(event.bookingId(), event);
    }

    public Map<String, BookingEvent> getIndexedBookings() {
        return Map.copyOf(openSearchIndex);
    }

    /**
     * Gated SQS fallback notice consumer (Section 4.1 & T6):
     *   - Only processes when SSM `worker/sqs-fallback` == "on".
     *   - Shares S3 conditional-put (`If-None-Match: *`) `notices/<eventId>` ledger with notices Lambda
     *     so every customer receives at most one notice.
     */
    public boolean processFallbackNotice(
            BookingEvent event,
            BooleanSupplier sqsFallbackEnabled,
            ConditionalNoticeLedger ledger,
            Consumer<BookingEvent> dispatcher) {
        if (!sqsFallbackEnabled.getAsBoolean()) {
            return false;
        }
        if (!ledger.tryClaim(event.eventId())) {
            return false;
        }
        dispatcher.accept(event);
        deliveredNotices.add(event.eventId());
        return true;
    }

    /** Warm-standby Temporal polling gate controlled by SSM `workers/temporal` (`on`|`off`). */
    public boolean shouldPollTemporal(String ssmFlagValue, boolean isPrimary) {
        if (ssmFlagValue != null && !ssmFlagValue.isBlank()) {
            return "on".equalsIgnoreCase(ssmFlagValue.trim());
        }
        return isPrimary;
    }

    public String getRegion() {
        return region;
    }
}

@RestController
@RequestMapping("/api/worker")
class WorkerStatusController {
    private final WorkerCoordinator coordinator;

    WorkerStatusController(WorkerCoordinator coordinator) {
        this.coordinator = coordinator;
    }

    @GetMapping("/status")
    public Map<String, Object> status() {
        return Map.of(
                "region", coordinator.getRegion(),
                "consumerGroup", coordinator.getConsumerGroup(),
                "indexedBookings", coordinator.getIndexedBookings().size());
    }
}
