# core/ledger — specification

Source of truth for money. Implements the franchisee model as Param clarified it on 20 Nov 2026,
PRD Sections 17, 18, 20 and Architecture Section 7.

## The franchisee model
1. **Join** — fee F unlocks 2F of goods at MRP (₹10,000 → ₹20,000). Brands are paid their rate
   (≤ 50% of MRP) out of the fee at day 30, so QAPDA is covered from day one.
2. **Refill** — the retailer restocks up to his limit and pays MRP minus his refill margin
   (configurable, default 40%, never below 20%). QAPDA keeps refill price minus brand rate.
   His margin is earned only on refill. Paid by UPI, or from his online-sales balance.
3. **Replace** — slow for fast within the limit, within 30 days. No money.
4. **Refund** — goods returned within 30 days → half their MRP back; all 2F returned → full fee.
- **Tiers** — fee ₹20K / ₹50K / ₹1L → limit ₹40K / ₹1L / ₹2L.
- **Online sales** — QAPDA collects, keeps a cut agreed with the retailer (configurable, to allow
  low prices and offers) or a service charge on his own goods, plus the gateway fee, and pays him the balance weekly.
- **Shop cash sales** post nothing; the scan only moves stock. Shop UPI sales on the QAPDA QR are passed to him less gateway.

## Rules
- All amounts are whole paise; percentages are basis points (1% = 100).
- Brand rate ≤ 50% of MRP; refill price can never fall below the brand rate.
- Every entry balances; entries are never edited or deleted (reversals only); one idempotency key per event.

## Events (`src/postings.ts`)
| Event | Function |
|---|---|
| Fee paid | `franchiseeFeePaid` |
| Piece passes day 30 → brand owed its rate | `pieceDay30Close` |
| Refill order paid | `refillPaid` |
| Customer pays online / rider QR | `customerPayment` |
| Online sale (brand cut or own-goods service charge) | `onlineSale` |
| Shop sale on QAPDA UPI QR | `posDigitalPayment` |
| Delivery fee | `deliveryFee` |
| Reverse freight / pickup | `reverseFreight` |
| Refill piece returned on exit | `refillReturned` (decision 0028; the territory referral share was removed) |
| Refund | `feeRefund` |
| Wallet recharge / usage | `walletRecharge`, `walletUsage` |

## Weekly settlement (`src/settlement.ts`)
Positive balances paid out (second approval above threshold); a negative franchisee balance
(e.g. reverse freight) is due in 3 days, then recovered from the fee. Refill needs a non-negative balance.

## Built (27 Nov 2026) — settlement engine in the database (migration 0022, decision 0017)
- Day 30 (daily, scheduler): pieces 30 days past receipt still with a shop → `piece_day30_close` per brand × shop.
- Weekly: statements per brand and shop; payouts recorded with UTR (`payout`); dues paid via the gateway (`due_collected`)
  or recovered from the fee after 3 days (`due_recovered_from_fee`); Refill blocked while overdue.
- One day-30 close and one weekly run at a time (0034); a weekly run counts only money not covered by open statements;
  a payout is refused if the balance no longer covers it; staff can void an open statement (`settle.void_statement`).
  A run never makes a payout larger than the balance or a due larger than the debt, and a payout cannot be marked paid
  while the shop spends its balance (same per-shop lock as refill-from-balance) (0037). A due is paid or recovered for
  the smaller of the statement and the shop's current debt (recovery only from the free fee); only a due the balance no
  longer shows at all is refused, and staff cancel it (0048).
  An open statement counts as cover only in its own direction: an open payout reduces the next payout, an open due
  the next due; a stale statement in the other direction is left for staff to void (0043).
- Payouts are started before the bank transfer ("Start payout", status `processing`; refill-from-balance cannot spend a
  started payout) and recorded after it ("Mark paid" with the UTR) (0044). A started payout is always recorded, because
  the money has left; if a charge made meanwhile (day-30 shortfall, reverse freight) takes the balance below zero, the
  next weekly run issues a due for it (0045).
- Fee reserve (decision 0028, 0038): exit refunds and due recovery use only the free fee = fee held − brand cost of the
  shop's fee-funded goods not yet past day 30 — pieces held (shelf, sold, in a return box), pieces on the way, and
  fee-funded orders not yet dispatched (0045). Left-over refill money for replacement pieces is only the brand cost of
  refill pieces accepted in Replace returns, less what day-30 closes already used (0045).
  Replacement goods are reserved only for the part the left-over refill money does not cover (0047).
  Replace credit not yet spent keeps the brand cost of its fee-funded pieces reserved until replacements are ordered
  (replacements use left-over refill money first), never more than half the MRP credit still open; released once the
  shop has sent an exit (Refund) box — a packed box can still be cancelled — or has exited (0049, 0051, 0054; decision 0035).
- Statements line by line since the party's previous statement (`settle.statement_lines`), CSV download; disputes within
  7 days of the run hold payout / recovery until QAPDA decides (`settle.disputes`); daily reconciliation of captured
  payments against their ledger entries (`settle.reconciliation`). Migration 0060, decision 0039.
  0063 (decision 0040): a due under an open dispute does not block Refill; when QAPDA decides, an open due gets 3
  fresh days to pay from the decision (a part-recovered or paid due keeps its date). One dispute per statement.
  0061: each statement also shows its opening balance (previous statement's cutoff), closing balance (this cutoff) and
  what earlier open statements already cover, so opening + lines = closing and the amount ties. Reconciliation also
  flags an entry whose amount differs from the payment, and no longer flags a replaced (voided) attempt of a payment
  that was later captured.
