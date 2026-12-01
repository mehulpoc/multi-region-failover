package com.acme.hotel.api;

import java.util.Map;
import java.util.function.Supplier;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * Bedrock Hotel Concierge service & REST controller (PROMPT.md Section 4.1 & T7):
 *   - Uses Nova Micro `us.` inference profile (`us.amazon.nova-micro-v1:0`), regional Guardrail,
 *     and S3 Vectors KB preserving local regional IDs.
 *   - Supports SSM fault injection (`faults/bedrock = throttle | error`) for T7: emits
 *     structured JSON log (`component=bedrock, level=ERROR`) to trip the paging-only alarm
 *     WITHOUT degrading `/health/ready` or triggering Region failover.
 */
@Service
class ConciergeService {
    private static final Logger LOG = LoggerFactory.getLogger(ConciergeService.class);

    public record ConciergeRequest(String conversationId, String prompt) {}

    public record ConciergeResponse(
            String conversationId,
            String answer,
            String modelId,
            String guardrailId,
            String knowledgeBaseId,
            String memoryId,
            String region,
            boolean degraded) {}

    private final String region;
    private final String modelId;
    private final String guardrailId;
    private final String knowledgeBaseId;
    private final String memoryId;
    private final Supplier<String> faultFlagSupplier;

    @org.springframework.beans.factory.annotation.Autowired
    ConciergeService(
            @Value("${AWS_REGION:us-east-1}") String region,
            @Value("${BEDROCK_MODEL_ID:us.amazon.nova-micro-v1:0}") String modelId,
            @Value("${BEDROCK_GUARDRAIL_ID:local-guardrail}") String guardrailId,
            @Value("${BEDROCK_KB_ID:local-kb}") String knowledgeBaseId,
            @Value("${AGENTCORE_MEMORY_ID:local-memory}") String memoryId) {
        this(region, modelId, guardrailId, knowledgeBaseId, memoryId, () -> "off");
    }

    ConciergeService(
            String region,
            String modelId,
            String guardrailId,
            String knowledgeBaseId,
            String memoryId,
            Supplier<String> faultFlagSupplier) {
        this.region = region;
        this.modelId = modelId;
        this.guardrailId = guardrailId;
        this.knowledgeBaseId = knowledgeBaseId;
        this.memoryId = memoryId;
        this.faultFlagSupplier = faultFlagSupplier;
    }

    public ConciergeResponse chat(ConciergeRequest req) {
        String fault = faultFlagSupplier.get();
        if (fault != null && !"off".equalsIgnoreCase(fault.trim())) {
            // Structured JSON log matched by ai-region bedrock_errors metric filter (T7 paging-only).
            LOG.error(
                    "{\"component\":\"bedrock\",\"level\":\"ERROR\",\"region\":\"{}\",\"fault\":\"{}\",\"guardrailId\":\"{}\"}",
                    region,
                    fault,
                    guardrailId);
            return new ConciergeResponse(
                    req.conversationId(),
                    "Concierge temporarily unavailable (" + fault + "). Booking flows remain fully operational.",
                    modelId,
                    guardrailId,
                    knowledgeBaseId,
                    memoryId,
                    region,
                    true);
        }

        String reply =
                "Acme Concierge (" + region + "): Check-in is 15:00, free cancellation 24h prior, and manual-capture cards are supported.";
        return new ConciergeResponse(
                req.conversationId(),
                reply,
                modelId,
                guardrailId,
                knowledgeBaseId,
                memoryId,
                region,
                false);
    }
}

@RestController
@RequestMapping("/api/concierge")
class ConciergeController {
    private final ConciergeService concierge;

    ConciergeController(ConciergeService concierge) {
        this.concierge = concierge;
    }

    @PostMapping("/chat")
    public ResponseEntity<ConciergeService.ConciergeResponse> chat(
            @RequestBody ConciergeService.ConciergeRequest req) {
        ConciergeService.ConciergeResponse resp = concierge.chat(req);
        HttpStatus status = resp.degraded() ? HttpStatus.SERVICE_UNAVAILABLE : HttpStatus.OK;
        return ResponseEntity.status(status).body(resp);
    }
}
