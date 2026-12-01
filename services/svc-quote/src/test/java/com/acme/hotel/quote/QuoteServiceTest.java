package com.acme.hotel.quote;

import static org.assertj.core.api.Assertions.assertThat;

import com.acme.hotel.common.model.HotelDtos.QuoteRequest;
import com.acme.hotel.common.model.HotelDtos.QuoteResponse;
import java.util.Optional;
import org.junit.jupiter.api.Test;

class QuoteServiceTest {

    @Test
    void silentlySkipsReadOnlyCacheWritesAndFallsBackToAuroraOnCacheOutage() {
        QuoteCachePort failingReadOnlyCache =
                new QuoteCachePort() {
                    @Override
                    public Optional<QuoteResponse> get(String quoteId) {
                        throw new RuntimeException("ElastiCache connection reset during promotion");
                    }

                    @Override
                    public void put(String quoteId, QuoteResponse quote) {
                        throw new RuntimeException("READONLY You can't write against a read only replica.");
                    }
                };

        QuoteService svc = new QuoteService(failingReadOnlyCache);
        QuoteResponse created = svc.createQuote(new QuoteRequest("hotel-1", "DELUXE", 2, 1, "USD"));
        assertThat(created.subtotalCents()).isEqualTo(44000L);
        assertThat(created.totalCents()).isEqualTo(49280L);

        QuoteResponse fetched = svc.getQuote(created.quoteId());
        assertThat(fetched.quoteId()).isEqualTo(created.quoteId());
        assertThat(fetched.fromCache()).isFalse();
    }
}
