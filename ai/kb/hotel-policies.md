# Acme Hotel Group — Guest & Cancellation Policies

- **Check-in / Check-out:** Check-in begins at 15:00 local time; check-out is 11:00 local time.
- **Cancellation Policy:** Free cancellation up to 24 hours before check-in. Refunds are issued idempotently using `refund-<bookingId>` back to the original payment method.
- **Payment Authorization:** Cards are authorized (`manual` capture) at quote confirmation and captured only after room holds are confirmed (`capture-<bookingId>`). Declined cards never create a booking.
- **Pets & Accessibility:** Service animals are always welcome at no fee; ADA-accessible rooms are available across all properties.
