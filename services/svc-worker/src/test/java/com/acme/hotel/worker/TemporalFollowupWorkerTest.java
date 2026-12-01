package com.acme.hotel.worker;

import static org.assertj.core.api.Assertions.assertThat;

import com.acme.hotel.common.model.HotelDtos.BookingEvent;
import com.acme.hotel.common.temporal.TemporalPollingGate;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;

class TemporalFollowupWorkerTest {

    @Test
    void standbyFollowupWorkerRespectsSuspendPollingAndDeduplicatesByBookingId() {
        AtomicReference<String> ssmFlag = new AtomicReference<>("off");
        TemporalPollingGate gate = new TemporalPollingGate(
                TemporalFollowupWorker.TASK_QUEUE,
                false,
                ssmFlag::get,
                new TemporalPollingGate.WorkerFactoryControl() {
                    @Override
                    public void startConnected() {}
                    @Override
                    public void suspendPolling() {}
                    @Override
                    public void resumePolling() {}
                });
        gate.start();

        TemporalFollowupWorker worker = new TemporalFollowupWorker(gate);
        BookingEvent ev = new BookingEvent(
                "evt-50", "BookingConfirmed", "bk-50", "hotel-1", "g@example.com",
                49280L, "USD", "us-west-2", Instant.now());
        List<String> executed = new ArrayList<>();

        // Warm standby (workers/temporal = off) -> suspended, ignores polls
        assertThat(worker.handleFollowupTask(ev, executed::add)).isFalse();
        assertThat(executed).isEmpty();

        // Failover flips workers/temporal = on -> resumes and runs followup-<bookingId> exactly once
        ssmFlag.set("on");
        gate.reconcile();
        assertThat(worker.handleFollowupTask(ev, executed::add)).isTrue();
        assertThat(worker.handleFollowupTask(ev, executed::add)).isFalse();
        assertThat(executed).containsExactly("followup-bk-50");
        assertThat(worker.completedCount()).isEqualTo(1);
    }
}
