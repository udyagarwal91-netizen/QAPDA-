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

## Built (27 Nov 2026) — customer returns and invoices (migration 0025, decision 0020; money code)
- `b2c.deliver(order, code, door_returns)`: Try and Buy hand-backs refunded at once; GST invoice for the rest.
- `request_return` (customer, 12 hours, returnable products), `decide_return` (QAPDA), `rider_return_jobs`,
  `return_pickup` (scan must match), `return_received` (shop scan → restock, refund `reversal`, rider pickup `reverse_freight`,
  credit note). `settle_due` waits for open returns and settles only kept items.

## Built (27 Nov 2026) — own products online (migration 0027, decision 0022; money code)
- `catalog.request_own_online` (owner, cap 25), `catalog.decide_own_online` (QAPDA), `b2c.nearby_own`; orders take
  `{own_item_id, qty}` lines (to that shop); pick takes own items from own stock; settlement adds the 5% service charge.

## Built (27 Nov 2026) — territories and offers (migration 0028, decision 0023; money code)
- `b2c.territories`, `set_territory` (QAPDA, no overlaps), `home_shop`; orders route to the home shop first; `home_shop_id`
  on the order; settlement posts the 3% `referral_share`; shop-specific online cut; offers credited at MRP basis.

## Acceptance timer and re-routing (migration 0032, decision 0025)
- Every paid order is offered to one shop (`b2c.offers`). Not accepted within `accept_minutes` (default 5) → the minute job
  `b2c.expire_offers` moves it to the nearest other online shop that can fill every brand line. Own-goods orders never move.
- `b2c.decline(ord, reason)`: the shop passes the order on; with no other shop it is cancelled and refunded.
- Nobody can take it → `escalated_at` is set and Admin → Riders lists it.
- A home shop that missed or declined the order keeps the referral share on it (PRD 19.6 as written; migration 0035 — decision 0025 §3 on hold for Param, money review A1).
- `b2c.acceptance(days)`: staff only.

## Return photos (migration 0032)
- The customer adds 1–4 photos (`b2c.add_return_photos`), stored at `return-photos/<customer>/<return>/photo-n.ext`,
  private; staff view through signed links.
