# core/payments — changelog

## 28 Nov 2026 — Money review of 0064 (0065)
- `payments.capture_gateway` (server only): checks the payment is still open and records it under one row lock; a retried
  verify of the same Razorpay payment answers "paid".
- `payments.unmatched`: money Razorpay took for a payment that was already closed or already paid is listed for QAPDA staff
  (posts nothing). The function no longer captures an authorised payment whose QAPDA payment is closed.
- Function input checks (payment, order, payment id and signature formats); Razorpay's record is read back after capture.
- Checks: `db/tests/checks_0065_review.sql`.

## 28 Nov 2026 — Razorpay test-mode checkout (0064, decision 0041)
- Edge Function `razorpay` (create order, verify signature and payment with Razorpay, then capture).
- `payments.attach_order` (server only). `payWithRazorpay` client helper; wired into Store OS, Brand Panel and Customer app.
- Checks: `db/tests/checks_0064_razorpay.sql`.
