package com.acme.hotel.api;

import static org.assertj.core.api.Assertions.assertThat;

import java.util.concurrent.atomic.AtomicReference;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;

class ConciergeServiceTest {

    @Test
    void preservesLocalIdsAndDegradesGracefullyOnSsmBedrockFaultInjection() {
        AtomicReference<String> fault = new AtomicReference<>("off");
        ConciergeService svc = new ConciergeService(
                "us-east-1",
                "us.amazon.nova-micro-v1:0",
                "gr-use1-123",
                "kb-use1-456",
                "mem-use1-789",
                fault::get);
        ConciergeController ctrl = new ConciergeController(svc);

        ResponseEntity<ConciergeService.ConciergeResponse> ok =
                ctrl.chat(new ConciergeService.ConciergeRequest("conv-1", "What is check-in time?"));
        assertThat(ok.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(ok.getBody().degraded()).isFalse();
        assertThat(ok.getBody().guardrailId()).isEqualTo("gr-use1-123");
        assertThat(ok.getBody().knowledgeBaseId()).isEqualTo("kb-use1-456");

        // T7 fault injection -> returns 503 degraded while preserving local IDs (never triggers failover)
        fault.set("throttle");
        ResponseEntity<ConciergeService.ConciergeResponse> degraded =
                ctrl.chat(new ConciergeService.ConciergeRequest("conv-1", "Policy?"));
        assertThat(degraded.getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
        assertThat(degraded.getBody().degraded()).isTrue();
        assertThat(degraded.getBody().guardrailId()).isEqualTo("gr-use1-123");
        assertThat(degraded.getBody().memoryId()).isEqualTo("mem-use1-789");
    }
}
