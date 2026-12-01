package com.acme.hotel.api;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

import com.acme.hotel.common.model.HotelDtos.PaymentIntentRequest;
import com.acme.hotel.common.model.HotelDtos.PaymentIntentResponse;
import org.junit.jupiter.api.Test;
import org.springframework.web.server.ResponseStatusException;

class StripePaymentServiceTest {

    @Test
    void enforcesTestKeyPolicyInNonProdAndVerifiesHmacWebhookSignature() {
        StripePaymentService nonProd = new StripePaymentService(false, "whsec_unit_test");
        nonProd.validateKeyPolicy("sk_test_12345");
        assertThatThrownBy(() -> nonProd.validateKeyPolicy("sk_live_danger"))
                .isInstanceOf(IllegalStateException.class);

        String payload = "{\"id\":\"evt_1\",\"type\":\"payment_intent.succeeded\"}";
        String ts = "1733000000";
        String sig = StripePaymentService.computeHmacSha256("whsec_unit_test", ts + "." + payload);

        assertThat(nonProd.verifyWebhookSignature(payload, "t=" + ts + ",v1=" + sig)).isTrue();
        assertThat(nonProd.verifyWebhookSignature(payload, "t=" + ts + ",v1=deadbeef")).isFalse();
    }

    @Test
    void createsManualCaptureIntentAndRejectsDeclinedCards() {
        StripePaymentService svc = new StripePaymentService(false, "whsec_unit_test");
        PaymentIntentResponse ok = svc.createManualCaptureIntent(
                new PaymentIntentRequest("qt-1", 49280L, "USD", "pm_card_visa"));
        assertThat(ok.captureMethod()).isEqualTo("manual");
        assertThat(ok.status()).isEqualTo("requires_capture");

        assertThatThrownBy(() -> svc.createManualCaptureIntent(
                new PaymentIntentRequest("qt-2", 49280L, "USD", "pm_card_chargeDeclined")))
                .isInstanceOf(ResponseStatusException.class);
    }
}
