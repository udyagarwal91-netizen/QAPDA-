# core/payments — changelog

## 28 Nov 2026 — Razorpay test-mode checkout (0064, decision 0041)
- Edge Function `razorpay` (create order, verify signature and payment with Razorpay, then capture).
- `payments.attach_order` (server only). `payWithRazorpay` client helper; wired into Store OS, Brand Panel and Customer app.
- Checks: `db/tests/checks_0064_razorpay.sql`.
