package com.acme.hotel.tax;

import com.acme.hotel.common.model.HotelDtos.TaxRequest;
import com.acme.hotel.common.model.HotelDtos.TaxResponse;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.stereotype.Service;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@SpringBootApplication(scanBasePackages = {"com.acme.hotel.tax", "com.acme.hotel.common"})
public class TaxApplication {
    public static void main(String[] args) {
        SpringApplication.run(TaxApplication.class, args);
    }
}

@Service
class TaxService {
    public TaxResponse calculate(TaxRequest req) {
        double rate = (req.hotelId() != null && req.hotelId().endsWith("-1")) ? 0.14 : 0.12;
        long tax = Math.round(req.subtotalCents() * rate);
        return new TaxResponse(req.subtotalCents(), tax, req.subtotalCents() + tax, rate);
    }
}

@RestController
@RequestMapping("/api/tax")
class TaxController {
    private final TaxService service;

    TaxController(TaxService service) {
        this.service = service;
    }

    @PostMapping("/calculate")
    public TaxResponse calculate(@RequestBody TaxRequest req) {
        return service.calculate(req);
    }
}
