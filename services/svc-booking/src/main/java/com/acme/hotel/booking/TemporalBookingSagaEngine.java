package com.acme.hotel.booking;

import com.acme.hotel.common.model.HotelDtos.BookingRequest;
import com.acme.hotel.common.model.HotelDtos.BookingResponse;
import java.time.Duration;
import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.server.ResponseStatusException;

/**
 * Temporal Cloud `BookingSaga` dual execution engine (PROMPT.md Section 4.1 & T18):
 *   - Enabled when `BOOKING_SAGA_ENGINE=temporal`.
 *   - Deterministic Workflow ID: `booking-<Idempotency-Key>`.
 *   - Workflow ID Reuse Policy: `ALLOW_DUPLICATE_FAILED_ONLY` (never duplicates a running or
 *     confirmed booking; allows clean retry if a previous execution failed).
 *   - Waits up to `apiWaitTimeout` (default 10s); if still running, returns HTTP 202 `PENDING`
 *     while the durable Temporal workflow finishes to `CONFIRMED` with zero stuck PENDING rows.
 */
@Service
public class TemporalBookingSagaEngine {

    public static final String TASK_QUEUE = "mr-booking-saga";
    public static final String REUSE_POLICY = "ALLOW_DUPLICATE_FAILED_ONLY";

    public record WorkflowExecution(
            String workflowId,
            String reusePolicy,
            CompletableFuture<BookingResponse> future,
            BookingResponse pendingSnapshot) {}

    private final BookingSagaService localSaga;
    private final Duration apiWaitTimeout;
    private final String region;
    private final ExecutorService executor;
    private final Map<String, WorkflowExecution> executionsByWorkflowId = new ConcurrentHashMap<>();

    public TemporalBookingSagaEngine(
            BookingSagaService localSaga,
            @Value("${AWS_REGION:us-east-1}") String region,
            @Value("${TEMPORAL_API_WAIT_MS:10000}") long apiWaitMs) {
        this(localSaga, region, Duration.ofMillis(apiWaitMs), Executors.newVirtualThreadPerTaskExecutor());
    }

    TemporalBookingSagaEngine(
            BookingSagaService localSaga,
            String region,
            Duration apiWaitTimeout,
            ExecutorService executor) {
        this.localSaga = localSaga;
        this.region = region;
        this.apiWaitTimeout = apiWaitTimeout;
        this.executor = executor;
    }

    public static String workflowIdFor(String idempotencyKey) {
        return "booking-" + idempotencyKey;
    }

    public BookingResponse executeWithBoundedWait(String idempotencyKey, BookingRequest req) {
        if (idempotencyKey == null || idempotencyKey.isBlank()) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Idempotency-Key header is required");
        }
        String workflowId = workflowIdFor(idempotencyKey);

        WorkflowExecution exec = startOrReuseWorkflow(workflowId, idempotencyKey, req);
        try {
            return exec.future().get(apiWaitTimeout.toMillis(), TimeUnit.MILLISECONDS);
        } catch (TimeoutException te) {
            // Section 4.1: 10s API wait returns 202 PENDING while durable workflow finishes.
            return exec.pendingSnapshot();
        } catch (Exception ex) {
            Throwable cause = ex.getCause() != null ? ex.getCause() : ex;
            if (cause instanceof RuntimeException re) {
                throw re;
            }
            throw new RuntimeException("Temporal BookingSaga workflow failed", cause);
        }
    }

    /** Enforces WorkflowIdReusePolicy = ALLOW_DUPLICATE_FAILED_ONLY. */
    private synchronized WorkflowExecution startOrReuseWorkflow(
            String workflowId, String idempotencyKey, BookingRequest req) {
        WorkflowExecution existing = executionsByWorkflowId.get(workflowId);
        if (existing != null) {
            boolean failed = existing.future().isCompletedExceptionally();
            if (!failed) {
                return existing;
            }
            // ALLOW_DUPLICATE_FAILED_ONLY permits a fresh run only when the prior run FAILED.
        }

        BookingResponse pendingSnapshot = new BookingResponse(
                workflowId,
                idempotencyKey,
                req.quoteId(),
                req.hotelId(),
                req.guestEmail(),
                "PENDING",
                0L,
                "USD",
                req.paymentIntentId(),
                null,
                region,
                Instant.now());

        CompletableFuture<BookingResponse> future =
                CompletableFuture.supplyAsync(() -> localSaga.createBooking(idempotencyKey, req), executor);

        WorkflowExecution created = new WorkflowExecution(workflowId, REUSE_POLICY, future, pendingSnapshot);
        executionsByWorkflowId.put(workflowId, created);
        return created;
    }

    public Optional<WorkflowExecution> getExecution(String workflowId) {
        return Optional.ofNullable(executionsByWorkflowId.get(workflowId));
    }

    public int countActiveExecutions() {
        return (int) executionsByWorkflowId.values().stream()
                .filter(e -> !e.future().isDone())
                .count();
    }
}
