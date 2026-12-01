package com.acme.hotel.booking;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.acme.hotel.common.model.HotelDtos.BookingRequest;
import com.acme.hotel.common.model.HotelDtos.BookingResponse;
import com.acme.hotel.common.temporal.TemporalPollingGate;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;

class TemporalBookingSagaTest {

    @Test
    void returns202PendingOnBoundedWaitTimeoutThenFinishesConfirmedWithZeroDuplicates() throws Exception {
        CountDownLatch releaseCapture = new CountDownLatch(1);
        BookingSagaServiceTest.StubPorts ports = new BookingSagaServiceTest.StubPorts() {
            @Override
            public void capture(String paymentIntentId, String idempotencyKey) {
                try {
                    releaseCapture.await(5, TimeUnit.SECONDS);
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                }
                super.capture(paymentIntentId, idempotencyKey);
            }
        };

        BookingSagaService saga = new BookingSagaService(
                ports, ports, ports, ports, ports, ports,
                Clock.fixed(Instant.parse("2026-11-30T12:00:00Z"), ZoneOffset.UTC),
                "us-west-2", "standby", "temporal");

        TemporalBookingSagaEngine engine = new TemporalBookingSagaEngine(
                saga, "us-west-2", Duration.ofMillis(120), Executors.newCachedThreadPool());
        BookingController controller = new BookingController(saga, engine);

        BookingRequest req = new BookingRequest("qt-t18", "hotel-1", "t18@example.com", 1, "pi_t18_1");
        ResponseEntity<BookingResponse> firstResp = controller.create("idem-t18", req);
        assertThat(firstResp.getStatusCode()).isEqualTo(HttpStatus.ACCEPTED);
        assertThat(firstResp.getBody().status()).isEqualTo("PENDING");
        assertThat(firstResp.getBody().bookingId()).isEqualTo("booking-idem-t18");

        // Concurrent replay while RUNNING reuses the exact same workflow (0 duplicate executions)
        ResponseEntity<BookingResponse> replayWhileRunning = controller.create("idem-t18", req);
        assertThat(replayWhileRunning.getStatusCode()).isEqualTo(HttpStatus.ACCEPTED);
        assertThat(ports.holds).hasSize(1);

        // Allow durable workflow to finish -> settles to CONFIRMED with zero stuck PENDING
        releaseCapture.countDown();
        BookingResponse settled = engine.getExecution("booking-idem-t18")
                .orElseThrow()
                .future()
                .get(5, TimeUnit.SECONDS);
        assertThat(settled.status()).isEqualTo("CONFIRMED");
        assertThat(engine.countActiveExecutions()).isZero();
        assertThat(ports.captures).hasSize(1);

        // Replay after CONFIRMED returns the exact same booking with 200 OK and 0 extra captures
        ResponseEntity<BookingResponse> replayAfterConfirm = controller.create("idem-t18", req);
        assertThat(replayAfterConfirm.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(replayAfterConfirm.getBody().bookingId()).isEqualTo(settled.bookingId());
        assertThat(ports.captures).hasSize(1);
    }

    @Test
    void allowDuplicateFailedOnlyPermitsRetryAfterFailure() {
        BookingSagaServiceTest.StubPorts ports = new BookingSagaServiceTest.StubPorts();
        ports.failCapture = true;
        BookingSagaService saga = new BookingSagaService(
                ports, ports, ports, ports, ports, ports,
                Clock.fixed(Instant.parse("2026-11-30T12:00:00Z"), ZoneOffset.UTC),
                "us-east-1", "primary", "temporal");
        TemporalBookingSagaEngine engine = new TemporalBookingSagaEngine(
                saga, "us-east-1", Duration.ofSeconds(2), Executors.newCachedThreadPool());

        BookingRequest req1 = new BookingRequest("qt-retry", "hotel-1", "r@example.com", 1, "pi_retry_1");
        assertThatThrownBy(() -> engine.executeWithBoundedWait("idem-retry", req1))
                .isInstanceOf(RuntimeException.class);
        assertThat(ports.cancelledAuths).contains("pi_retry_1");

        // ALLOW_DUPLICATE_FAILED_ONLY permits retrying the exact same workflowId `booking-idem-retry`
        // on the same TemporalBookingSagaEngine after prior execution failed.
        ports.failCapture = false;
        BookingRequest req2 = new BookingRequest("qt-retry", "hotel-1", "r@example.com", 1, "pi_retry_2");
        BookingResponse ok = engine.executeWithBoundedWait("idem-retry", req2);
        assertThat(ok.status()).isEqualTo("CONFIRMED");
    }

    @Test
    void warmStandbyPollingGateStaysConnectedSuspendedUntilSsmTurnsOn() {
        List<String> lifecycle = new ArrayList<>();
        AtomicReference<String> ssmFlag = new AtomicReference<>("off");

        TemporalPollingGate gate = new TemporalPollingGate(
                TemporalBookingSagaEngine.TASK_QUEUE,
                false,
                ssmFlag::get,
                new TemporalPollingGate.WorkerFactoryControl() {
                    @Override
                    public void startConnected() {
                        lifecycle.add("startConnected");
                    }

                    @Override
                    public void suspendPolling() {
                        lifecycle.add("suspendPolling");
                    }

                    @Override
                    public void resumePolling() {
                        lifecycle.add("resumePolling");
                    }
                });

        gate.start();
        assertThat(gate.isConnected()).isTrue();
        assertThat(gate.isPollingSuspended()).isTrue();

        // Failover runbook sets SSM workers/temporal = on
        ssmFlag.set("on");
        assertThat(gate.reconcile()).isTrue();
        assertThat(gate.isPollingSuspended()).isFalse();

        // Failback cool_down resets SSM workers/temporal = off
        ssmFlag.set("off");
        assertThat(gate.reconcile()).isFalse();
        assertThat(gate.isPollingSuspended()).isTrue();
        assertThat(lifecycle).containsExactly("startConnected", "suspendPolling", "resumePolling", "suspendPolling");
    }
}
