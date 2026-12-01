package com.acme.hotel.availability;

import com.acme.hotel.common.model.HotelDtos.AvailabilityResponse;
import com.acme.hotel.common.model.HotelDtos.HoldRequest;
import com.acme.hotel.common.model.HotelDtos.HoldResponse;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;

@SpringBootApplication(scanBasePackages = {"com.acme.hotel.availability", "com.acme.hotel.common"})
public class AvailabilityApplication {
    public static void main(String[] args) {
        SpringApplication.run(AvailabilityApplication.class, args);
    }
}

@Service
class AvailabilityService {
    private static final int DEFAULT_INVENTORY = 50;
    private final Map<String, Integer> inventoryByHotel = new ConcurrentHashMap<>();
    private final Map<String, HoldResponse> holdsByBookingId = new ConcurrentHashMap<>();
    private final String region;

    AvailabilityService(@Value("${AWS_REGION:us-east-1}") String region) {
        this.region = region;
    }

    public AvailabilityResponse checkAvailability(String hotelId, String checkIn, String checkOut) {
        int available = inventoryByHotel.getOrDefault(hotelId, DEFAULT_INVENTORY);
        return new AvailabilityResponse(hotelId, checkIn, checkOut, available, region);
    }

    /** Idempotent room hold keyed by bookingId (Section 4.1 Booking Saga Step 2). */
    public synchronized HoldResponse holdRooms(HoldRequest request) {
        HoldResponse existing = holdsByBookingId.get(request.bookingId());
        if (existing != null) {
            return existing;
        }
        int current = inventoryByHotel.getOrDefault(request.hotelId(), DEFAULT_INVENTORY);
        if (request.rooms() <= 0 || current < request.rooms()) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Insufficient room inventory");
        }
        inventoryByHotel.put(request.hotelId(), current - request.rooms());
        HoldResponse hold = new HoldResponse(request.bookingId(), request.hotelId(), request.rooms(), "HELD");
        holdsByBookingId.put(request.bookingId(), hold);
        return hold;
    }

    public synchronized HoldResponse confirmHold(String bookingId) {
        HoldResponse existing = holdsByBookingId.get(bookingId);
        if (existing == null) {
            throw new ResponseStatusException(HttpStatus.NOT_FOUND, "Hold not found");
        }
        if ("RELEASED".equals(existing.status())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "Hold already released");
        }
        HoldResponse confirmed = new HoldResponse(existing.holdId(), existing.hotelId(), existing.rooms(), "CONFIRMED");
        holdsByBookingId.put(bookingId, confirmed);
        return confirmed;
    }

    public synchronized HoldResponse releaseHold(String bookingId) {
        HoldResponse existing = holdsByBookingId.get(bookingId);
        if (existing == null) {
            return new HoldResponse(bookingId, "unknown", 0, "RELEASED");
        }
        if ("RELEASED".equals(existing.status())) {
            return existing;
        }
        int current = inventoryByHotel.getOrDefault(existing.hotelId(), DEFAULT_INVENTORY);
        inventoryByHotel.put(existing.hotelId(), current + existing.rooms());
        HoldResponse released = new HoldResponse(existing.holdId(), existing.hotelId(), existing.rooms(), "RELEASED");
        holdsByBookingId.put(bookingId, released);
        return released;
    }
}

@RestController
@RequestMapping("/api/availability")
class AvailabilityController {
    private final AvailabilityService service;

    AvailabilityController(AvailabilityService service) {
        this.service = service;
    }

    @GetMapping
    public AvailabilityResponse check(
            @RequestParam String hotelId,
            @RequestParam(defaultValue = "2026-12-10") String checkIn,
            @RequestParam(defaultValue = "2026-12-12") String checkOut) {
        return service.checkAvailability(hotelId, checkIn, checkOut);
    }

    @PostMapping("/holds")
    public HoldResponse hold(@RequestBody HoldRequest req) {
        return service.holdRooms(req);
    }

    @PostMapping("/holds/{bookingId}/confirm")
    public HoldResponse confirm(@PathVariable String bookingId) {
        return service.confirmHold(bookingId);
    }

    @PostMapping("/holds/{bookingId}/release")
    public HoldResponse release(@PathVariable String bookingId) {
        return service.releaseHold(bookingId);
    }
}
