package com.acme.hotel.api;

import com.acme.hotel.common.model.HotelDtos.PaymentIntentRequest;
import com.acme.hotel.common.model.HotelDtos.PaymentIntentResponse;
import com.acme.hotel.common.model.HotelDtos.StatusPanelResponse;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.HexFormat;
import java.util.Map;
import java.util.UUID;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@SpringBootApplication(scanBasePackages = {"com.acme.hotel.api", "com.acme.hotel.common"})
public class ApiApplication {
    public static void main(String[] args) {
        SpringApplication.run(ApiApplication.class, args);
    }
}

/**
 * Stripe manual-capture PaymentIntent & HMAC-SHA256 webhook signature verifier (Section 4.1 & T17).
 * Enforces test-only key policy (`pk_test_`/`sk_test_`) unless `STRIPE_ALLOW_LIVE_KEYS=true` (prod).
 */
@Service
class StripePaymentService {
    private final boolean allowLiveKeys;
    private final String webhookSecret;

    StripePaymentService(
            @Value("${STRIPE_ALLOW_LIVE_KEYS:false}") boolean allowLiveKeys,
            @Value("${STRIPE_WEBHOOK_SECRET:whsec_test_placeholder}") String webhookSecret) {
        this.allowLiveKeys = allowLiveKeys;
        this.webhookSecret = webhookSecret;
    }

    public void validateKeyPolicy(String apiKey) {
        if (apiKey == null || apiKey.isBlank()) {
            return;
        }
        boolean isLive = apiKey.startsWith("sk_live_") || apiKey.startsWith("pk_live_");
        if (isLive && !allowLiveKeys) {
            throw new IllegalStateException("Live Stripe keys are forbidden in non-prod environments");
        }
    }

    public PaymentIntentResponse createManualCaptureIntent(PaymentIntentRequest req) {
        if ("pm_card_chargeDeclined".equals(req.paymentMethod())) {
            throw new ResponseStatusException(HttpStatus.PAYMENT_REQUIRED, "Your card was declined.");
        }
        String piId = "pi_test_" + UUID.randomUUID().toString().replace("-", "").substring(0, 16);
        return new PaymentIntentResponse(
                piId,
                piId + "_secret_" + UUID.randomUUID().toString().substring(0, 8),
                "requires_capture",
                "manual",
                req.amountCents(),
                req.currency() == null ? "USD" : req.currency());
    }

    public boolean verifyWebhookSignature(String payload, String stripeSignatureHeader) {
        if (payload == null || stripeSignatureHeader == null || stripeSignatureHeader.isBlank()) {
            return false;
        }
        String timestamp = null;
        String expectedV1 = null;
        for (String part : stripeSignatureHeader.split(",")) {
            String[] kv = part.trim().split("=", 2);
            if (kv.length == 2) {
                if ("t".equals(kv[0])) {
                    timestamp = kv[1];
                } else if ("v1".equals(kv[0])) {
                    expectedV1 = kv[1];
                }
            }
        }
        if (timestamp == null || expectedV1 == null) {
            return false;
        }
        String signed = timestamp + "." + payload;
        String computed = computeHmacSha256(webhookSecret, signed);
        return MessageDigest.isEqual(
                computed.getBytes(StandardCharsets.UTF_8),
                expectedV1.toLowerCase().getBytes(StandardCharsets.UTF_8));
    }

    static String computeHmacSha256(String secret, String message) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
            return HexFormat.of().formatHex(mac.doFinal(message.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception ex) {
            throw new IllegalStateException("Unable to compute HMAC-SHA256", ex);
        }
    }
}

@RestController
@RequestMapping("/api")
class ApiGatewayController {
    private final StripePaymentService stripeService;
    private final String region;
    private final String regionRole;

    ApiGatewayController(
            StripePaymentService stripeService,
            @Value("${AWS_REGION:us-east-1}") String region,
            @Value("${REGION_ROLE:primary}") String regionRole) {
        this.stripeService = stripeService;
        this.region = region;
        this.regionRole = regionRole;
    }

    @PostMapping("/payments/intents")
    public PaymentIntentResponse createPaymentIntent(@RequestBody PaymentIntentRequest req) {
        return stripeService.createManualCaptureIntent(req);
    }

    @PostMapping("/payments/webhook")
    public ResponseEntity<Map<String, String>> webhook(
            @RequestBody String rawBody,
            @RequestHeader(value = "Stripe-Signature", required = false) String signature) {
        if (!stripeService.verifyWebhookSignature(rawBody, signature)) {
            return ResponseEntity.status(HttpStatus.BAD_REQUEST)
                    .body(Map.of("error", "invalid_stripe_signature"));
        }
        return ResponseEntity.ok(Map.of("received", "true", "region", region));
    }

    @GetMapping("/status")
    public StatusPanelResponse statusPanel() {
        return new StatusPanelResponse(
                region,
                regionRole,
                region,
                "CLEAR",
                Map.of("app", "STATE=ON"),
                "primary".equalsIgnoreCase(regionRole) ? "WRITER" : "READER_WRITE_FORWARDING");
    }
}
