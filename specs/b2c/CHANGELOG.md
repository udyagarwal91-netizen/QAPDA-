# Changelog — b2c

## 28 Nov 2026 — Pay with Razorpay (decision 0041)
- When the gateway is Razorpay, payment screens open Razorpay Checkout; the server verifies the payment. Test buttons stay in mock mode.

## 0.1.0 — 2026-11-27
- Migration 0023 (money code — fresh review before merge): online orders end to end. core/b2c client. Customer web app.
  Decision 0018.

## 0.2.0 — 2026-11-27
- Migration 0025: Try and Buy at the door, customer returns with reverse pickup and refunds, online GST invoice and credit
  notes, settlement on kept items (money code). Decision 0020.

## 0.3.0 — 2026-11-27
- Migration 0027: own products online (request, approval, catalogue, mixed orders, service charge). Decision 0022.

## 0.4.0 — 2026-11-27
- Migration 0028: territories and routing, referral share, QAPDA offers funded from the cut, agreed online cut. Decision 0023.

## 0.5.0 — 2026-11-27
- Migration 0032: 5-minute acceptance timer with re-routing to the next shop with stock, shop decline with reason,
  acceptance rate for QAPDA, photos on customer returns (private bucket `return-photos`). Decision 0025.

## 0.6.0 — 2026-11-27
- Migration 0038: no territory referral share at settlement (Param, decision 0028). Routing unchanged.

## 0.7.0 — 2026-11-27
- Migration 0040: customer ratings and complaints (`b2c.feedback`, `rate_order`), quality watch `b2c.own_quality` (staff). Decision 0030.

## 0.8.0 — 2026-11-27
- Migration 0042: `b2c.nearby_shops`, `b2c.place_order_at` (customer picks a store; refused if it lacks the items);
  cart store choice. Decision 0032.
