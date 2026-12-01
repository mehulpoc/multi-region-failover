package com.acme.hotel.common.health;

import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

/**
 * Standard health endpoints for all 6 microservices (Section 4.1 & 4.2):
 *  - /health/ingress : ALB/NLB & S2 ingress probe (always 200 when container is reachable).
 *  - /health/ready   : S2 readiness & Self Canary probe (returns 503 if dependency/fault degrades readiness).
 */
@RestController
public class HealthController {

    private final AtomicBoolean ready = new AtomicBoolean(true);
    private final String serviceName;
    private final String region;
    private final String adminToken;

    public HealthController(
            @Value("${spring.application.name:unknown}") String serviceName,
            @Value("${AWS_REGION:us-east-1}") String region,
            @Value("${ADMIN_TOKEN:}") String adminToken) {
        this.serviceName = serviceName;
        this.region = region;
        this.adminToken = adminToken;
    }

    @GetMapping("/health/ingress")
    public ResponseEntity<Map<String, Object>> ingress() {
        return ResponseEntity.ok(Map.of("status", "OK", "service", serviceName, "region", region));
    }

    @GetMapping("/health/ready")
    public ResponseEntity<Map<String, Object>> ready() {
        if (!ready.get()) {
            return ResponseEntity.status(HttpStatus.SERVICE_UNAVAILABLE)
                    .body(Map.of("status", "NOT_READY", "service", serviceName, "region", region));
        }
        return ResponseEntity.ok(Map.of("status", "READY", "service", serviceName, "region", region));
    }

    @PostMapping("/admin/faults/ready")
    public ResponseEntity<Map<String, Object>> setReady(
            @RequestParam("ready") boolean isReady,
            @RequestHeader(value = "X-Admin-Token", required = false) String token) {
        if (!adminToken.isEmpty() && !adminToken.equals(token)) {
            return ResponseEntity.status(HttpStatus.FORBIDDEN).body(Map.of("error", "forbidden"));
        }
        ready.set(isReady);
        return ResponseEntity.ok(Map.of("service", serviceName, "ready", ready.get()));
    }

    public void markReady(boolean isReady) {
        ready.set(isReady);
    }

    public boolean isReady() {
        return ready.get();
    }
}
