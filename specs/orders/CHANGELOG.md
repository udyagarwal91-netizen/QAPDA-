# Changelog — orders

## 0.1.0 — 2026-11-25
- Migration 0011: `franchise.fee_tiers` (limit always 2 × fee; add / retire by QAPDA staff). core/orders: tier checks.

## 0.2.0 — 2026-11-25
- Migration 0013 (money code — fresh review before merge): fee claims by bank transfer, staff confirm/reject, ledger
  posting `franchisee_fee_paid`, purchase limit = 2 × confirmed fees, upgrade pays the difference. core/orders: fees.

## 0.3.0 — 2026-11-26
- Migration 0014: first B2B order (95%–105% of the limit), sub-orders per brand, locked prices and box contents, stock held
  at placement, cancellation (shop / QAPDA), start packing, ship-to. core/orders: cart and box checks. Decision 0010.

## 0.4.0 — 2026-11-26
- Migration 0015: seal a box against the order's exact contents (`orders.seal_box`, `orders.packed_boxes`), dispatch only
  when all boxes are sealed (`orders.dispatch_sub_order`), cancelling a brand's part unpacks its boxes. core/orders: `sealBox`,
  `dispatchSubOrder`.

## 0.5.0 — 2026-11-26
- Migration 0016: receive by box (`box_for_receiving`, `receive_box`, `report_boxes_not_received`, `my_boxes`),
  `orders.discrepancies`, `sub_orders.received_at`. core/orders: `boxForReceiving`, `receiveDelivery`,
  `reportBoxesNotReceived`, `boxSummary`, `PROBLEM_LABEL`. Decision 0011.

## 0.6.0 — 2026-11-27
- Migration 0020: refill orders (money code — fresh review before merge). core/orders: `refillRoom`, `refillPrices`,
  `placeRefill`, `refillPay`, `refillCheck`. Decision 0015.

## 0.7.0 — 2026-11-27
- Migration 0021: returns to the brand, replace credit and replace orders, exit refund (fee_refund), reverse freight
  (money code). core/orders: returns client. Decision 0016.

## 0.8.0 — 2026-11-27
- Migration 0024: `orders.decide_discrepancy` (QAPDA). core/orders: `decideDiscrepancy`, `OUTCOME_LABEL`. Decision 0019.

## 0.9.0 — 2026-11-27
- Migration 0026: tier upgrade — `orders.upgrade_due`, `orders.place_upgrade` (95%–105% of 2 × top-up, no money);
  refill / replace / refund paused while due; `refill_room` shows what is due. core/orders: `placeUpgrade`, `upgradeCheck`.
  Decision 0021.

## 0.10.0 — 2026-11-27
- Migration 0028: `orders.negotiations`, `ask_terms`, `decide_terms` (accept / counter / reject). Decision 0023.

## Refill suggestions — 2026-11-27
- Migration 0032: `orders.refill_suggestions(shop)` — sold in the shop and online plus missed online in 14 days, less
  shelf stock. Shown in the Store OS refill cart and the daily summary. Decision 0025.

## Returns money — 2026-11-27
- Migration 0038: exit refund = half MRP of fee-funded pieces (from the free fee) + the refill price of refill pieces
  (refill posting reversed). Decision 0028.

## Replace credit by brand part — 2026-11-27
- Migration 0053 (money code): `orders.replace_mrp_used`; `replace_credit` and `unspent_fee_credit` subtract only brand
  parts of Replace orders that are not cancelled. Decision 0037. Also in: 0051 (reviewer's fixes L1/L3) and 0052
  (sponsored placements fixes B1/B2/S1/S2/L1).

## Money review of 0051 / 0052 / 0053 — 2026-11-27
- Migration 0054: `shop_exiting` counts an exit box only once it is sent (M1). SPEC: `replace_credit` by brand part (0053).

## Replace closed on exit — 2026-11-28
- Migration 0057 (money code): `place_replace` refuses once the shop's Refund box is sent / received or the shop has exited. Decision 0038 (Param).
