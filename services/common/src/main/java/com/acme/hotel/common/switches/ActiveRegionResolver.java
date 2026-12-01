package com.acme.hotel.common.switches;

import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.atomic.AtomicReference;
import java.util.function.Function;

/**
 * Polls `active-region/<app>` from both S3 switch buckets (never DNS) to select the active
 * Region's MSK Kafka bootstrap servers (Section 4.1).
 */
public class ActiveRegionResolver {

    private final List<String> switchBuckets;
    private final String activeRegionKey;
    private final Map<String, String> bootstrapByRegion;
    private final Function<String, Optional<String>> bucketReader;
    private final AtomicReference<String> cachedActiveRegion;

    public ActiveRegionResolver(
            List<String> switchBuckets,
            String activeRegionKey,
            Map<String, String> bootstrapByRegion,
            String defaultRegion,
            Function<String, Optional<String>> bucketReader) {
        this.switchBuckets = List.copyOf(switchBuckets);
        this.activeRegionKey = activeRegionKey;
        this.bootstrapByRegion = Map.copyOf(bootstrapByRegion);
        this.bucketReader = bucketReader;
        this.cachedActiveRegion = new AtomicReference<>(defaultRegion);
    }

    public String refresh() {
        for (String bucket : switchBuckets) {
            try {
                Optional<String> raw = bucketReader.apply(bucket + "/" + activeRegionKey);
                if (raw.isPresent()) {
                    String candidate = raw.get().trim();
                    if (bootstrapByRegion.containsKey(candidate)) {
                        cachedActiveRegion.set(candidate);
                        return candidate;
                    }
                }
            } catch (RuntimeException ignored) {
                // Fall through to second switch bucket for cross-Region resilience.
            }
        }
        return cachedActiveRegion.get();
    }

    public String getActiveRegion() {
        return cachedActiveRegion.get();
    }

    public String getActiveBootstrapServers() {
        return bootstrapByRegion.getOrDefault(cachedActiveRegion.get(), "");
    }

    public static String parseSwitchState(String payload) {
        if (payload == null) {
            return "UNKNOWN";
        }
        for (String part : payload.trim().split(";")) {
            int eq = part.indexOf('=');
            if (eq > 0 && "STATE".equalsIgnoreCase(part.substring(0, eq).trim())) {
                return part.substring(eq + 1).trim().toUpperCase();
            }
        }
        return "UNKNOWN";
    }
}
