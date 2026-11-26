# apps/store-os — specification

Expo mobile app for franchisees. Sources: PRD 18 (franchisee fee model), 19 (Store OS), 16.3–16.5 (receive and return), 17 (pricing).

## B2B core slice (build now)
1. **Join** — phone OTP, KYC, choose tier, pay franchisee fee (UPI) → limit shown (2× fee at MRP).
2. **Buy** — multi-brand catalogue of live products; box rules as set by the brand; cart shows MRP value against the
   remaining limit; first order must fill the limit.
3. **Receive** — scan box QR → all pieces received; discrepancy button.
4. **Stock** — pieces by product, colour, size; days since receipt; day-25 warnings.
5. **Refill** — what has sold (scanned), refill price per piece (MRP − his margin), pay by UPI or from balance.
6. **Replace** — pick slow pieces (within 30 days) → pick fast sellers of equal MRP → scan into return box.
7. **Refund** — return goods within 30 days → shows half-MRP refund before confirming.
8. **Account** — balance with QAPDA, weekly statements, dues.

## Shop slice (next)
- **POS:** scan piece → cart → customer mobile (optional) → payment (QAPDA UPI QR, card, cash) → GST invoice in his name
  → piece marked sold. **Goods bought from QAPDA ring up at QAPDA's price and discount; the POS must not let him change
  or discount them.** Own products: he sets price freely.
- Own products: unlimited in POS; QR/barcode labels printed from the app; online listing capped (default 20–30, admin-approved).
- Stock audit scan (default monthly); missing pieces treated as sold (no longer returnable).
- Offline billing with ordered sync; Bluetooth receipt printer (two or three certified models).

## Rules
- Franchisee sees only his own stock, orders and money (database-enforced).
- Every brand piece leaving the shop must be scanned.
- Large-text, Hindi / Tamil / Telugu / Kannada-ready labels; usable one-handed.

## Built (25 Nov 2026) — decision 0009
B2B core items 1 (Join: login, KYC, choose tier, pay the fee — by bank transfer until Razorpay) and the limit display.
Web version: https://qapda-store-os.vercel.app. Next: Buy (multi-brand cart, first order fills the limit), Receive,
Stock, Refill, Replace, Refund, Account. Test script: `specs/store-os/tests/plain-english.md`.

## Built (26 Nov 2026) — decisions 0010, 0011
- Buy: catalogue, product, cart (first order 95%–105% of the limit), My orders.
- Receive (owner or cashier): scan the box label (camera in the browser, scanner or typed) → contents by product,
  colour and size → "Receive all" (pieces become the shop's, 30-day clock starts) or "Something is missing" → scan the
  pieces you have → the rest are reported. Refuses a box already received, not yet dispatched, for another shop (raised),
  or not on any order; explains a piece sticker scanned in place of a box label.
- POS core (decision 0012, `specs/pos/SPEC.md`): Sell, Tax invoice, Today's sales. Switch `pos.sales`.
- My products (decision 0013): the shop's own goods, price, stock, labels; sold at the POS. Switch `pos.own_products`.
- Stock and Stock count (decision 0014): brand pieces with days since receipt, day-25 alert on Home, monthly count.
- My orders: boxes received n of N per brand, "Receive boxes", "The other boxes have not come", open problems.
  Switch `inventory.receive_by_box`.
