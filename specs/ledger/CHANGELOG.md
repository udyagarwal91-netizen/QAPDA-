# Changelog — ledger

## 0.1.0 — 2026-11-20
- First version (Foundation phase). See SPEC.md.

## 2026-11-26 — migration 0017 (money code, review before merge)
- `ledger.post_entry`: posts a balanced entry once per idempotency key, creating accounts as needed; only database functions call it.
- Fix: the balance check runs with full rights, so an entry posted during a shop's action is checked against all its lines.
- First use: `pos_digital_payment` (core/ledger `posDigitalPayment`) on a captured shop UPI / card sale.

## 2026-11-27 — refill (money code, review before merge)
- `refillPaid`: QAPDA's share may be negative (decision 0007): the margin account is debited and the brand still gets its
  full rate. `refillPrice` no longer refuses a price below the brand rate (the 20% minimum stays).
- New `refillCancelled`: a paid refill part cancelled before dispatch goes back to the shop's balance.
- Database: `orders.refill_paid` / `orders.refill_part_cancelled` post the same lines (migration 0020).

## 2026-11-27 — returns (money code, review before merge)
- `ledger.balance(org, kind)`; exit refund posts `fee_refund` (= core/ledger feeRefund, capped at the fee held);
  return boxes post `reverse_freight` (= reverseFreight) when QAPDA sets a charge.

## 2026-11-27 — day-30 close and settlement (money code, review before merge)
- `pieceDay30Close` takes `paidFrom` ('fee' for first stock and replacements, 'refill' for refills).
- Migration 0022: `settle.run_day30` (daily job), `settle.run_week`, `mark_paid` (payout), `pay_due` / `due_paid`
  (due_collected), `recover_due` (due_recovered_from_fee), `refill_blocked`, `my_balance`; `ledger.party_balances`.
  core/ledger client. Decision 0017.

## 2026-11-27 — online orders (money code, review before merge)
- Migration 0023 posts `customer_payment`, `online_sale`, `delivery_fee` and refund `reversal` as in core/ledger.

## Wallet — 2026-11-27
- Migration 0029: posts `wallet_recharge`, `wallet_usage` and AI refund reversals (core/engage). Money code. Decision 0024.

## Money review fixes — 2026-11-27
- Report: docs/reviews/money-review-pr2.md (fresh review session). Migration 0034 = the reviewer's fix for blockers B1, B2:
  day-30 close and weekly run serialised; weekly run nets open statements; payout refused when the balance no longer
  covers it; `settle.void_statement`. Checks: db/tests/checks_0034.sql.
- Migration 0035: S3 (gateway fee booked on refills, dues, wallet recharges — QAPDA bears it, as before), S4 (cancelled
  online order: escrow credited the full refund, the gateway keeps its fee), S5 (one balance-spending action per shop /
  wallet at a time), A2 (decline locks the order), A1 (home shop keeps the referral share per PRD 19.6 until Param decides).

## QAPDA pays the gateway fee — 2026-11-27
- Migration 0036 (money code): online settlement and POS UPI/card credit the shop the full amount; the gateway fee stays
  QAPDA's cost. `splitOnlineSale.toRetailer` = price − cut; `posDigitalPayment` books the fee to `gateway_fees`. Decision 0027.

## Re-review of 0034 / 0035 — 2026-11-27
- Migration 0037 (money code, needs its own fresh review): R1 weekly run caps a payout at the balance and a due at the debt;
  `pay_due` / `recover_due` refuse a due the current balance no longer shows (no fee taken for a debt that is gone);
  R2 `mark_paid` and `recover_due` take the per-shop balance lock used by refill-from-balance; N1 `orders.place_refill`
  not executable by PUBLIC. Checks: db/tests/checks_0037.sql. Report: docs/reviews/money-review-pr2.md.

## Fee reserve, refill returns, no referral — 2026-11-27
- Migration 0038 (money code): `settle.fee_reserved` / `fee_free` / `refill_money_free` / `my_fee`; day-30 close never
  takes the fee below zero (shortfall → shop's balance); replace pieces paid from left-over refill money first; due
  recovery and exit refunds use only the free fee; refill pieces returned on exit refund the refill price
  (`refillReturned`); `referralShare` removed. Decision 0028.

## Locked rates, payout approval — 2026-11-27
- Migration 0039 (money code): `b2c.orders.cut_bps / service_bps / rider_paise` locked by trigger; `settle_due` uses them.
  `settle.approve_payout`, `approval_threshold` (default ₹50,000), `set_approval_threshold` (admin); `mark_paid` needs a
  different approver above the threshold. Admin → Settlements "Approve (large payout)". Decision 0029.

## Review of 0037 — 2026-11-27
- Migration 0043 (money code, needs its own fresh review; posts no money): a weekly run counts only open statements in
  the same direction as the balance (a payout covers a payout, a due covers a due), so a stale open statement no longer
  makes every later run issue another statement for the same money. Checks: db/tests/checks_0043.sql.
  Report: docs/reviews/money-review-pr2.md ("Review of 0037").

## Start payout — 2026-11-27
- Migration 0044 (money code): statement status `processing`; `settle.start_payout`; `mark_paid` only after start;
  void releases a started payout; run_week counts started payouts; refill from balance cannot spend a started payout.
  Admin → Settlements: Start payout → Mark paid. Decision 0033.

## Review of 0038 / 0039 / 0043 / 0044 — 2026-11-27
- Migration 0045 (money code, needs its own fresh review): G1 left-over refill money counted exactly
  (`orders.returns.refill_left_paise`, `settle.refill_money_uses`), so a replacement piece can no longer spend the money
  of refill pieces not yet delivered; G2 the fee reserve also covers fee-funded goods ordered or on the way; G3 a started
  payout is always recorded by "Mark paid". Checks: db/tests/checks_0045.sql (fails on the PR head, passes with 0045).
  Report: docs/reviews/money-review-pr2.md ("Review of 0038 / 0039 / 0043 / 0044").

## Review of 0038–0044 — 2026-11-27
- Migration 0045 = the fresh reviewer's fixes G1 (left-over refill money counted exactly), G2 (fee reserve also covers
  fee-funded goods ordered or on the way — Param to confirm), G3 (a started payout is always recorded; an overdraw
  becomes a due). Needs its own fresh review. 0046: settlement functions closed to PUBLIC (note 6). Admin asks before
  cancelling a started payout (note 7).

## Review of 0045 — 2026-11-27
- Migration 0047 (money code, needs its own fresh review): H1 the fee reserve counts replacement goods only for the part
  left-over refill money does not cover, so an exit refund is no longer cut. Checks: db/tests/checks_0047.sql (fails
  on the PR head, passes with 0047). Report: docs/reviews/money-review-pr2.md ("Review of 0045").

## Review of 0047 — 2026-11-27
- Fresh review of 0047: OK to merge, no change to the migration. Added a second check to db/tests/checks_0047.sql: a
  replacement only partly covered by left-over refill money, one piece still on the way, the free fee taken out before
  each of two day-30 closes; the fee still pays every brand cost and nothing is charged to the shop (fails without
  0047). Report: docs/reviews/money-review-pr2.md ("Review of 0047").

## Second review of 0037; Param's decision 0034 — 2026-11-27
- Migration 0048 (money code, ported from branch review/money-0037-fixes where it was 0038): pay_due and recover_due
  take the smaller of the due and the current debt (recovery still only from the free fee), so a shop whose debt shrank
  can still pay and refills unblock. Store OS shows the amount actually charged. Needs a fresh review.
- Decision 0034 (Param): fee reserved until the return period ends, incl. goods ordered / on the way; on exit a
  replacement piece and unused replace credit give back only fee; second payout approval kept, no cap.

## Unspent Replace credit reserved — 2026-11-27
- Migration 0049 (money code): `orders.returns.fee_left_paise`, `orders.unspent_fee_credit`; `settle.fee_reserved` adds it;
  released on exit. Decision 0035 (Param chose A for K1).

## Money review of 0049 — 2026-11-27
- Migration 0051 (money code, needs a short fresh review): a cancelled Refund (exit) box no longer releases unspent
  Replace credit (L1); the credit reserve is capped at half the MRP Replace credit still open (L3). `orders.shop_exiting`.
  `checks_0049` now cancels the parent order too, as `cancel_sub_order` does. Open for Param: L2.

## Money review of 0051 / 0052 / 0053 — 2026-11-27
- Migration 0054 (money code, needs a short fresh review): unspent Replace credit is released only once an exit box is
  sent (or the shop has exited), not when it is only packed (M1). `checks_0049` / `checks_0051` send the exit box.

## Statements, disputes, reconciliation — 2026-11-28
- Migration 0060 (money code): `ledger.party_lines`, `settle.statement_lines`, `settle.disputes`, `dispute_statement`
  (7 days), `decide_dispute`, hold in `start_payout` / `recover_due`, `settle.reconciliation(day)`. Store OS My money and
  Brand Panel Settlements: lines, CSV, dispute. Admin: disputes on Settlements, new Reconciliation page. Decision 0039.

## Review of 0060 — 2026-11-28 (branch review/money-pr2-0060)
- Migration 0061 (money code, display and checks only — no posting changed): `settle.statement_lines` returns
  `opening_paise`, `closing_paise`, `on_earlier_statements_paise`; `settle.reconciliation` checks entry amounts, ignores a
  voided attempt when a later one for the same due / refill / order / recharge was captured, and reads payments and
  ledger through module functions (`payments.decided_between`, `payments.captured_exists`, `ledger.entry_gateway_paise`,
  `ledger.balance_at`). CSV adds opening / closing rows. Checks: `db/tests/checks_0061.sql`.
  Report: docs/reviews/money-review-pr2.md ("Review of 0060").

## Disputed due clock — 2026-11-28
- Migration 0063 (money code): `refill_blocked` ignores dues under an open dispute; `decide_dispute` gives an open due 3
  fresh days from the decision. Decision 0040 (Param).
- Fresh money review of 0063 (docs/reviews/money-review-pr2.md, "Review of 0063"): OK to merge. Added
  `db/tests/checks_0064.sql` (part-recovered / paid dues keep their date; no second dispute) and SPEC / test-script lines.
