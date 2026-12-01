package com.acme.hotel.common.model;

import java.time.Instant;
import java.util.Map;

/** Shared domain DTOs across all 6 hotel-booking microservices. */
public final class HotelDtos {
    private HotelDtos() {}

    public record AvailabilityResponse(
            String hotelId, String checkIn, String checkOut, int availableRooms, String region) {}

    public record HoldRequest(String bookingId, String hotelId, int rooms) {}

    public record HoldResponse(String holdId, String hotelId, int rooms, String status) {}

    public record QuoteRequest(String hotelId, String roomType, int nights, int rooms, String currency) {}

    public record QuoteResponse(
            String quoteId,
            String hotelId,
            String roomType,
            int nights,
            int rooms,
            long subtotalCents,
            long taxCents,
            long totalCents,
            String currency,
            boolean fromCache,
            Instant expiresAt) {}

    public record TaxRequest(String hotelId, long subtotalCents, String currency) {}

    public record TaxResponse(long subtotalCents, long taxCents, long totalCents, double taxRate) {}

    public record BookingRequest(
            String quoteId, String hotelId, String guestEmail, int rooms, String paymentIntentId) {}

    public record BookingResponse(
            String bookingId,
            String idempotencyKey,
            String quoteId,
            String hotelId,
            String guestEmail,
            String status,
            long totalCents,
            String currency,
            String paymentIntentId,
            String captureIdempotencyKey,
            String region,
            Instant createdAt) {}

    public record BookingEvent(
            String eventId,
            String eventType,
            String bookingId,
            String hotelId,
            String guestEmail,
            long totalCents,
            String currency,
            String region,
            Instant occurredAt) {}

    public record PaymentIntentRequest(
            String quoteId, long amountCents, String currency, String paymentMethod) {}

    public record PaymentIntentResponse(
            String paymentIntentId,
            String clientSecret,
            String status,
            String captureMethod,
            long amountCents,
            String currency) {}

    public record StatusPanelResponse(
            String region,
            String regionRole,
            String activeRegion,
            String latchState,
            Map<String, String> switches,
            String auroraRole) {}
}
