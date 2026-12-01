package com.acme.hotel.common;

import static org.assertj.core.api.Assertions.assertThat;

import com.acme.hotel.common.health.HealthController;
import com.acme.hotel.common.switches.ActiveRegionResolver;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;

class CommonTest {

    @Test
    void activeRegionResolverFallsBackToSecondSwitchBucketOnOutage() {
        ActiveRegionResolver resolver =
                new ActiveRegionResolver(
                        List.of("bucket-use1", "bucket-usw2"),
                        "active-region/app1",
                        Map.of(
                                "us-east-1", "b-1.use1.kafka:9098",
                                "us-west-2", "b-1.usw2.kafka:9098"),
                        "us-east-1",
                        path -> {
                            if (path.startsWith("bucket-use1/")) {
                                throw new RuntimeException("us-east-1 unreachable");
                            }
                            return Optional.of("us-west-2\n");
                        });

        assertThat(resolver.refresh()).isEqualTo("us-west-2");
        assertThat(resolver.getActiveBootstrapServers()).isEqualTo("b-1.usw2.kafka:9098");
    }

    @Test
    void parsesSwitchWireFormatAndHealthFaultToggle() {
        assertThat(ActiveRegionResolver.parseSwitchState("STATE=OFF;v=3;by=runbook")).isEqualTo("OFF");
        assertThat(ActiveRegionResolver.parseSwitchState("STATE=ON;v=4;by=failback")).isEqualTo("ON");

        HealthController hc = new HealthController("svc-api", "us-east-1", "secret-token");
        assertThat(hc.ingress().getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(hc.ready().getStatusCode()).isEqualTo(HttpStatus.OK);

        assertThat(hc.setReady(false, "wrong").getStatusCode()).isEqualTo(HttpStatus.FORBIDDEN);
        assertThat(hc.setReady(false, "secret-token").getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(hc.ready().getStatusCode()).isEqualTo(HttpStatus.SERVICE_UNAVAILABLE);
        assertThat(hc.ingress().getStatusCode()).isEqualTo(HttpStatus.OK);
    }
}
