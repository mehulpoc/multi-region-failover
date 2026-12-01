package com.acme.hotel.tax;

import static org.assertj.core.api.Assertions.assertThat;

import com.acme.hotel.common.model.HotelDtos.TaxRequest;
import com.acme.hotel.common.model.HotelDtos.TaxResponse;
import org.junit.jupiter.api.Test;

class TaxServiceTest {

    @Test
    void calculatesDeterministicOccupancyTax() {
        TaxService svc = new TaxService();
        TaxResponse resp = svc.calculate(new TaxRequest("hotel-1", 50000L, "USD"));
        assertThat(resp.taxRate()).isEqualTo(0.14);
        assertThat(resp.taxCents()).isEqualTo(7000L);
        assertThat(resp.totalCents()).isEqualTo(57000L);
    }
}
