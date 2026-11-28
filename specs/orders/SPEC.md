# core/orders — specification (B2B core slice)

Sources: PRD 16 (box and piece QR), 18 (franchisee fee model), 13.1 (B2B returns), 20.6 (freight). Money postings: `specs/ledger/SPEC.md`.

## Franchisee purchase limit
- Limit = 2 × fee paid (₹10,000 → ₹20,000 at MRP). Tiers double the same way.
- Stock on hand (at MRP) + open orders (at MRP) may never exceed the limit.
- **First order** must fill the full limit (compulsory first buy). Valued at MRP; no payment beyond the fee.
- **Refill order:** only for value already sold; the franchisee pays MRP − refill margin before dispatch
  (UPI or from his balance — `refillPaid`). Refill needs a non-negative balance.
- **Tier upgrade:** pays the difference; compulsory upgrade order of 2× the top-up; Replace / Refill / Refund paused until placed.

## B2B order lifecycle
`cart → placed → paid (refill only) → allocated to brands → packing → dispatched → received (box-wise) → closed`
- One multi-brand cart and one checkout; split into one sub-order per brand.
- Buyer-decided boxes (SO, BP, BO…) store the exact colour/size contents chosen; that is the packing instruction.

## Packing and dispatch (brand)
- Packer opens the sub-order, starts a box, scans each piece; `checkBox` (core/inventory-qr) must pass to seal.
- On seal: box serial issued, label printed (box QR, order ID, box n of N, brand, franchisee, piece list).
- Dispatch marks every box and piece `dispatched`. Forward freight is QAPDA's cost.

## Receiving (franchisee)
- Scan a box QR → every piece in it becomes `received`, holder = franchisee, `received_at` = now (starts the 30-day clock).
- Box not on this franchisee's order → refused. Missing box on a multi-box order → discrepancy to admin and brand.
- Optional spot-check scans of pieces inside.

## Replace and Refund (within 30 days, QR intact — `canReturnToBrand`)
- **Replace:** pieces scanned into a return box; equal MRP value of fast sellers ordered; no money; reverse freight charged.
- Replace is closed once the shop's Refund box is sent or received by the brand, or the shop has exited (0057, decision 0038).
- **Refund (exit):** pieces returned; franchisee credited half their MRP from the fee (`feeRefund`); all goods → full fee.
- Return box may differ from the original box (re-boxing); a new return-box serial is issued.
- After day 30 nothing can be returned; the daily clock posts `pieceDay30Close` for the brand.

## Needs a new migration
`orders.b2b_orders`, `orders.b2b_sub_orders`, `orders.order_lines`, `orders.box_plans`, `orders.returns`, `orders.return_lines`,
and `franchise.fees` (tier, fee paid, limit) — all with `org_id` and row-level security like 0006.

## Built (25 Nov 2026) — decision 0009
- Franchisee fee by bank transfer: `franchise.claim_fee_payment`, `confirm_fee_claim` (posts `franchisee_fee_paid`),
  `reject_fee_claim`, `fee_state` (fee paid, limit = 2 × fee, open claim, last rejection). QAPDA bank details in
  `config.settings` (`config.set_setting`, staff only). Migration 0013 — money code, needs a fresh review before merge.

## Built (26 Nov 2026) — decision 0010
- First order: `orders.place_first_order` — one multi-brand cart, split into `sub_orders` per brand; each line keeps one
  box's exact contents (the packing instruction); `line_skus` lock MRP and brand rate per SKU. 95%–105% of the limit.
  Box contents checked by `catalog.box_problem` (same rules and words as core/orders `boxProblem`). Stock held through
  catalog functions (`lock_skus`, `take_stock`, `return_stock`) — the orders module never writes catalog tables.
- Cancel: `orders.cancel_my_order` (shop, whole order, before packing); `orders.cancel_sub_order` (QAPDA, a brand's part,
  before dispatch). `orders.start_packing` (brand owner or packing). `orders.ship_to` (brand sees where to ship).
- Not yet (then): packing station with piece and box QR, dispatch, receive by box, refill and upgrade orders.

## Built (26 Nov 2026) — packing and dispatch (migration 0015)
- `orders.seal_box(sub_order, line, box_serial, piece_serials)` — the brand's packer seals one planned box: the pieces must
  match that line's box contents exactly (checked by `inventory.pack_box`); returns the box number (n of N). Recorded in
  `orders.packed_boxes` (one row per sealed box, row-level security: brand, the shop it is for, QAPDA). Switch `inventory.box_labels`.
- `orders.dispatch_sub_order(sub_order)` — only when every planned box is sealed ("N box(es) still to pack" otherwise);
  boxes and pieces become `dispatched`; the shop sees "On the way".
- `orders.cancel_sub_order` now also unpacks sealed boxes (pieces go back to the brand's stock).
- Not yet (then): receive by box in Store OS, refill and upgrade orders.

## Built (26 Nov 2026) — receive by box (migration 0016, decision 0011)
- `orders.box_for_receiving(shop, box)` — what is in the box, or why not (not on any order; another shop — logged and
  raised once; already received; not dispatched). `orders.receive_box(shop, box, missing)` — receives through
  `inventory.receive_box`; missing pieces raised; the part is `received` (with `received_at`) when all its boxes are in.
  `orders.report_boxes_not_received(shop, sub)`. `orders.my_boxes(shop)`. Owner or cashier; switch `inventory.receive_by_box`.
- `orders.discrepancies` (wrong_shop, missing_pieces, boxes_not_received; open/resolved) — visible to QAPDA, the brand and
  the shop; written only by these functions. Deciding them is not built yet (returns and settlement).
- Not yet (then): deciding problems, refill and upgrade orders.

## Built (27 Nov 2026) — refill (migration 0020, decision 0015; money code)
- `orders.refill_room` (limit, stock, on the way, free, balance), `orders.refill_prices` (MRP − margin per SKU from
  `catalog.refill_price`, most specific rule wins), `orders.place_refill` (any live product in whole boxes, within the
  free limit; UPI / card through the gateway, or the balance), `orders.refill_paid` (posts `refill_paid`, releases parts
  to brands), `orders.refill_part_cancelled` (posts `refill_cancelled`). Shop and QAPDA cancellations handle refills.
- Not yet (then): deciding receiving problems, upgrade orders.

## Built (27 Nov 2026) — returns, replace, refund (migration 0021, decision 0016; money code)
- `orders.returns`; `check_return_piece`, `pack_returns` (one box per brand; `inventory.pack_return_box`), `cancel_return`,
  `send_return` (reverse freight posted if set), `inspect_return` (brand; `inventory.receive_return_box` restocks;
  missing → `return_missing` discrepancy; exit → `fee_refund`), `replace_credit` (accepted MRP less the brand parts of Replace orders not cancelled — 0053), `place_replace` (no money).
  `ledger.balance` for balances read by other modules.

