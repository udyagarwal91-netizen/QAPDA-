# core/b2c — online orders and delivery

Migration 0023, decision 0018. Switch `b2c.orders`. Apps: customer (web), Store OS "Online orders", Admin "Riders".

## Built (27 Nov 2026)
- `b2c.shop_profiles` (location, radius, online, own delivery) — `b2c.set_shop` (owner).
- `b2c.nearby(lat, lng)` — brand products in stock at online shops in range (`catalog.customer_catalog`).
- `b2c.place_order` — nearest shop with every item; delivery fee by slab; gateway payment (`b2c_order`); `b2c.order_paid`
  posts `customer_payment`. `b2c.cancel` (refund = reversal).
- Shop: `accept`, `pick` (scan; sizes must match; pieces sold), `handover` (own / qapda). Rider: `rider_jobs`,
  `rider_accept`, `rider_pickup` (scan must match), `deliver` (4-digit code, shop boy or rider), `rider_earnings`.
- `b2c.settle_due` (hourly job): `online_sale` + `delivery_fee` after the return window. `b2c.add_rider` (staff).
- Riders: organisation kind `rider`, role `rider`.

## Next
Customer returns and reverse pickup, try-and-buy, online GST invoice, own products online, maps and live tracking,
SMS / WhatsApp updates, installable Customer and Fleet apps.
