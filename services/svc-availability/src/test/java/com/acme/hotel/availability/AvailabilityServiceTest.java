package com.acme.hotel.availability;

import static org.assertj.core.api.Assertions.assertThat;

import com.acme.hotel.common.model.HotelDtos.HoldRequest;
import com.acme.hotel.common.model.HotelDtos.HoldResponse;
import org.junit.jupiter.api.Test;

class AvailabilityServiceTest {

    @Test
    void holdConfirmAndReleaseAreIdempotentAndPreserveInventory() {
        AvailabilityService svc = new AvailabilityService("us-east-1");
        int initial = svc.checkAvailability("hotel-1", "2026-12-10", "2026-12-12").availableRooms();

        HoldResponse first = svc.holdRooms(new HoldRequest("bk-1", "hotel-1", 2));
        HoldResponse duplicate = svc.holdRooms(new HoldRequest("bk-1", "hotel-1", 2));
        assertThat(first.status()).isEqualTo("HELD");
        assertThat(duplicate).isEqualTo(first);
        assertThat(svc.checkAvailability("hotel-1", "2026-12-10", "2026-12-12").availableRooms())
                .isEqualTo(initial - 2);

        HoldResponse confirmed = svc.confirmHold("bk-1");
        assertThat(confirmed.status()).isEqualTo("CONFIRMED");

        HoldResponse released = svc.releaseHold("bk-1");
        HoldResponse releasedAgain = svc.releaseHold("bk-1");
        assertThat(released.status()).isEqualTo("RELEASED");
        assertThat(releasedAgain.status()).isEqualTo("RELEASED");
        assertThat(svc.checkAvailability("hotel-1", "2026-12-10", "2026-12-12").availableRooms())
                .isEqualTo(initial);
    }
}
