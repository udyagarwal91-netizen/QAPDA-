# Changelog — store-os

## 28 Nov 2026 — Pay with Razorpay (decision 0041)
- When the gateway is Razorpay, payment screens open Razorpay Checkout; the server verifies the payment. Test buttons stay in mock mode.

## 0.1.0 — 2026-11-25
- Expo 57 app (web version on Vercel): login with SMS code and authenticator (owner), shop registration with GST/PAN
  checks and document upload, joining steps, franchisee fee by bank transfer (tier, QAPDA bank details, UTR),
  purchase limit. Switches `store.app`, `franchise.fee_payment`. Decision 0009.

## 0.2.0 — 2026-11-26
- Catalogue (brands, live products), product (box type, colour and size choices, boxes), cart with limit bar and the
  95%–105% first-order window, My orders (status per brand, cancel before packing). Switch `orders.b2b_cart`.

## 0.3.0 — 2026-11-26
- Receive by box (owner and cashier): camera scan in the browser, receive all or report missing pieces, boxes received
  per brand on My orders, report boxes not come. Decision 0011. Switch `inventory.receive_by_box`.

## 0.4.0 — 2026-11-26
- POS: Sell (scan, QAPDA price, customer mobile, cash / UPI / card with the test gateway), tax invoice (print, WhatsApp),
  returns with credit note, Today's sales. Owner and cashier. Switch `pos.sales`. Decision 0012.

## 0.5.0 — 2026-11-26
- My products: add / change (owner), stock in and corrections, price labels (roll or A4), barcode scan; Sell takes own
  products by code with quantities; invoice shows quantities; returns by line. Camera reads printed barcodes where the
  browser can. Web build fix: tslib for the PDF library. Switch `pos.own_products`. Decision 0013.

## 0.6.0 — 2026-11-26
- Stock: brand pieces by product with days since receipt, closing / past-30 filters, value at MRP; Home shows the
  day-25 alert. Stock count: scan the shelf, see what is missing, owner finishes. Decision 0014.

## 0.7.0 — 2026-11-27
- Refill: Home "Refill — buy more"; the cart shows the free limit, what the shop pays and earns per line and in total,
  and pays by UPI / card (test gateway) or from the QAPDA balance; My orders shows refills and lets an unpaid or
  not-yet-packed refill be cancelled. Decision 0015.

## 0.8.0 — 2026-11-27
- Send goods back: Replace or Refund (exit), scan pieces (30-day and ownership checks), one box per brand, box label,
  mark sent, status and results; replace credit → "Order as replacement — no payment" in the cart. Decision 0016.

## 0.9.0 — 2026-11-27
- My money: balance with QAPDA, fee held, weekly statements, pay a due by UPI (test gateway), refill-blocked notice.

## 0.10.0 — 2026-11-27
- Online orders: shop location (GPS / test), online on/off, own delivery boy on/off; accept, pick by scan, own boy with
  the customer's code or call a QAPDA rider; cancel with refund. Decision 0018.

## 0.11.0 — 2026-11-27
- Upgrade order: after a tier top-up is confirmed, the cart becomes "Your upgrade order" (2 × top-up at MRP, no payment);
  refill / replace / refund paused until it is placed.

## 0.12.0 — 2026-11-27
- My products: "Sell online (needs QAPDA approval)" / "Take off online" with status. Online orders: own products need no scan.

## 0.13.0 — 2026-11-27
- Prices and terms: QAPDA offers (current and coming), ask for a better refill margin or a lower online cut, request history.

## Timer, suggestions, summary, photos — 2026-11-27
- Online orders: accept countdown, decline with reason. Refill cart: suggestions. My money: today's summary. Migration 0032, decision 0025.

## Offline billing — 2026-11-27
- Sell works without internet (cash, saved price pack, auto-send); the web app opens offline; Today's sales lists offline bills. Migration 0033, decision 0026.

## Quality watch — 2026-11-27
- My products: QAPDA's suggested online price with Use / Keep my price. Migration 0040, decision 0030.

## Campaign opt-in — 2026-11-27
- Prices and terms: each QAPDA offer shows where the discount comes from; the owner can put his own products in or out. Migration 0041.

## Dues capped at the current debt — 2026-11-27
- My money: paying a due charges what the shop owes now, if less than the statement; the payment card shows that amount. Migration 0048.
