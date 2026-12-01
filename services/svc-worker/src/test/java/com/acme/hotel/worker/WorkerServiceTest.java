package com.acme.hotel.worker;

import static org.assertj.core.api.Assertions.assertThat;

import com.acme.hotel.common.model.HotelDtos.BookingEvent;
import java.time.Instant;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import org.junit.jupiter.api.Test;

class WorkerServiceTest {

    @Test
    void enforcesDistinctRegionConsumerGroupAndIdempotentOpenSearchIndexing() {
        WorkerCoordinator east = new WorkerCoordinator("us-east-1");
        WorkerCoordinator west = new WorkerCoordinator("us-west-2");
        assertThat(east.getConsumerGroup()).isEqualTo("svc-worker-us-east-1");
        assertThat(west.getConsumerGroup()).isEqualTo("svc-worker-us-west-2");

        BookingEvent ev = new BookingEvent("evt-1", "BookingConfirmed", "bk-1", "hotel-1", "a@b.com", 49280L, "USD", "us-east-1", Instant.now());
        west.indexBooking(ev);
        west.indexBooking(ev);
        assertThat(west.getIndexedBookings()).hasSize(1);
    }

    @Test
    void gatedSqsFallbackSharesConditionalNoticeLedgerWithZeroDuplicates() {
        WorkerCoordinator worker = new WorkerCoordinator("us-east-1");
        Set<String> s3Ledger = new HashSet<>();
        ConditionalNoticeLedger ledger = s3Ledger::add;
        List<BookingEvent> sent = new ArrayList<>();
        BookingEvent ev = new BookingEvent("evt-99", "BookingConfirmed", "bk-99", "hotel-1", "a@b.com", 20000L, "USD", "us-east-1", Instant.now());

        // Disabled by default -> no processing
        assertThat(worker.processFallbackNotice(ev, () -> false, ledger, sent::add)).isFalse();
        assertThat(sent).isEmpty();

        // Enabled during T6 Lambda outage -> first claim delivers, replay skips
        assertThat(worker.processFallbackNotice(ev, () -> true, ledger, sent::add)).isTrue();
        assertThat(worker.processFallbackNotice(ev, () -> true, ledger, sent::add)).isFalse();
        assertThat(sent).hasSize(1);

        // Warm-standby Temporal worker polling gate
        assertThat(worker.shouldPollTemporal("off", false)).isFalse();
        assertThat(worker.shouldPollTemporal("on", false)).isTrue();
    }
}
