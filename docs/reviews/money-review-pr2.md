# Money review — PR #2 (`claude/keen-tesla-679xam` → `main`)

Separate, fresh review required by CLAUDE.md rule 8. Reviewed on 27 Nov 2026 at commit `adfe87f`; addendum for `2eafece` (migration 0032) at the end.
The reviewer did not write this code.

**Scope:** `core/ledger/**`, `core/payments` (README / spec), and every SQL function that posts to the ledger or moves
money in migrations 0013, 0017, 0020–0023, 0025–0031.

**How it was checked**
- `pnpm test`: 127 passed. `pnpm typecheck`: clean. `pnpm db:test`: all checks pass.
- The suspected bugs were reproduced in a throwaway local Postgres with all migrations and the existing fixtures.
  Nothing was run against qapda-qa.
- Every posting function was compared, line by line, with `core/ledger/src/postings.ts` and with PRD sections 17–20
  and decisions 0007 and 0011–0024.

## Verdict: **Not OK** to merge as it stands. **OK after fixes**: B1 and B2 must be fixed (a proposed fix is on this branch), and Param must answer the questions under S1–S3.

What is right (checked, no change needed):
- Every entry balances, and the database enforces it.
- The journal is append-only; nothing updates or deletes journal rows.
- All money is integer paise, and SQL rounding is half-up like `pctOf`.
- Refill price and QAPDA's share match `refillPaid`, including the negative share (decision 0007).
- The online split matches PRD 17.3/20.3: the cut, the 5% service charge on own goods, the 3% referral share, and offers funded from QAPDA's cut.
- Idempotency keys are unique per event.
- `ledger.post_entry` can be called only by service_role.
- `payments.capture` cannot be called from an app.
- `payments.test_decide` is refused unless the gateway mode is `mock` and the payment itself was a mock one.

---

## Blockers

### B1 — Two day-30 closes at the same moment pay the brand twice, out of the shop's fee
`supabase/migrations/0022_settlement.sql:102` (`settle.run_day30`).

**What is wrong**
- `pieces_due_day30` reads the pieces without locking them.
- The idempotency key contains a new random run id each time.
- So if the 00:35 scheduler run and a staff click on "Run day-30 close" overlap, both runs see the same pieces and both post.

**Reproduced** with a piece at brand rate ₹100:
- brand_payable went from ₹0 to **₹200**;
- the shop's fee held went down by **₹200**.

At a real shop's scale (for example a ₹20,000 first stock = ₹10,000 of brand cost on one day) the brand would be owed
₹20,000 instead of ₹10,000, and the shop's fee would be emptied.

**Fix (on this branch, migration 0033):** `pg_advisory_xact_lock` at the start, so only one run happens at a time. The second run waits, then sees the pieces already closed.
- Tested with two parallel sessions: the second run closed 0 pieces and the brand was credited once.

### B2 — Each weekly run re-counts money that is still on an open statement, so payouts and dues can be doubled
`0022_settlement.sql:120` (`settle.run_week`), `:141` (`settle.mark_paid`).

**What is wrong**
- `run_week` makes statements from the **whole** ledger balance.
- The payout is only posted when staff press "Mark paid".
- So any second run before then (next week's run, or a double click) makes another statement for the same money.

**Reproduced:**
- A brand owed ₹200 got two open payouts of ₹200.
- Both could be marked paid, leaving the brand overpaid: its balance went to **−₹200**.

The same thing happens to dues:
- A shop owing ₹3,000 gets a second ₹3,000 due the next week.
- If both are "recovered from fee", ₹6,000 leaves the fee, and the extra ₹3,000 then becomes a payout of cash to the shop.

**A related gap: `mark_paid` never re-checks the balance.**
- Example: a shop has ₹10,000 on an open payout statement and spends that ₹10,000 on a refill paid from its balance (`orders.place_refill`, `0026_upgrade.sql:131`).
- QAPDA then pays out the ₹10,000 by bank transfer as well.
- So QAPDA has handed over ₹10,000 it only gets back as a due.

**Fix (on this branch, migration 0033):**
- The weekly run is serialised.
- It counts only `balance − (open payouts − open dues)`.
- `mark_paid` refuses a payout that the current balance no longer covers.
- New `settle.void_statement` (staff only, no money posts) clears a stale statement; the next run then counts afresh.
- Checks: `db/tests/checks_0033.sql`.

Follow-up, not in this fix: refill-from-balance should also subtract open payouts.

---

## Should-fix (before real money flows; S1–S3 need Param's rule, as CLAUDE.md rule 9 requires)

### S1 — The fee can be spent twice: exit refunds and due recovery take fee money that day 30 still needs
`0021_returns.sql:233` (`refund := least(found_mrp / 2, fee held)`), `0022_settlement.sql:195` (`recover_due`).

**What is wrong**
- Both refunds and due recovery use the **whole** fee still held.
- But part of that fee is still needed to pay brands at day 30 for first-stock pieces that are not yet closed (sold or still on the shelf).
- Nothing stops `franchisee_fee_held` going negative, and nothing flags it when it does.

**Example**
1. Fee ₹10,000; first stock ₹20,000 MRP at a brand rate of 50%.
2. Day 10: an overdue ₹3,000 due is recovered from the fee. Fee left: ₹7,000.
3. Day 25: the shop exits and returns ₹10,000 MRP. Refund = ₹5,000. Fee left: ₹2,000.
4. Day 30: ₹10,000 MRP of sold first stock closes. Brand cost ₹5,000 is taken from the fee. Fee left: **−₹3,000**.

QAPDA pays the brand ₹5,000 that the fee no longer covers. The ₹3,000 due was never really collected, so QAPDA is out of pocket ₹3,000.

**Suggested fix**
- Cap refunds and recoveries at: fee held − (brand rate of fee-funded pieces still open at that shop).
- Treat a negative fee held as a due, with Refill blocked.
- **Ask Param:** what an exiting shop gets when its fee is short.

### S2 — Refilled pieces sent back are funded from the wrong pot
`0021_returns.sql:233` and `0022_settlement.sql` (`orders.piece_origin`, decision 0017 §1).

**What is wrong**
- A refilled piece was paid for by the shop. Its brand cost sits in `stock_clearing`.
- If that piece is sent back within 30 days:
  - **Replace:** the replacement piece is order kind `replace`, so at day 30 its brand rate is taken from the **fee**. The refill money stays stuck in `stock_clearing` forever, because nothing pays that account out.
  - **Exit:** the refund is half the MRP, also taken **from the fee**. The money the shop paid for the refill again stays stuck in `stock_clearing`.

**Example:** MRP ₹1,000, brand rate ₹400, refill price ₹600, sent back for replace.
- The fee loses ₹400.
- ₹400 sits unused in stock clearing.
- QAPDA keeps the ₹200 share on a piece it took back.

**Ask Param:**
- Does Replace or Refund apply to refilled pieces?
- If it does, should the shop get its refill price back (a reversal of `refill_paid`)?

### S3 — Gateway fees on refills, dues and wallet recharges are never booked, so escrow is overstated
`0020_refill.sql:195`, `0022_settlement.sql:180`, `0029_wallet_ai_whatsapp.sql:64`.

**What is wrong**
- `payments.capture` works out the fee: 2% (`fee_paise`).
- But `refill_paid`, `due_paid` and `recharge_paid` record the full amount as arriving in `escrow_cash`.
- POS and B2C payments are booked correctly, as amount − fee.

**Seen in the local data:** a ₹1,560 refill had ₹31.20 of fee that was never recorded. At 2%, ₹1 lakh of refills a week means ₹2,000 a week of real cost missing from the books, and the gateway reconciliation (PRD 20.5) will never match.

**Fix:** post the fee as `debit gateway_fees` and the net amount as `debit escrow_cash`.
- **Ask Param** who bears it. Today QAPDA silently does; the brand rate must not be cut.

### S4 — Cancelling a paid online order books as if the gateway returns its fee
`0023_b2c.sql:252` (`b2c.cancel`).

**What is wrong**
- The customer is refunded the full total, but the escrow is credited only total − fee.
- The gateway fee is "un-booked".
- In reality Razorpay keeps its fee, so escrow ends up ₹fee lower than the ledger says: ₹18.40 on a ₹920 order.
- Partial returns (`b2c.refund_lines`) already do this correctly.

**Fix:** use two lines, `debit collections_pending total / credit escrow_cash total`, and leave the fee as QAPDA's cost.

### S5 — Concurrent spends can overdraw a balance
**Refill from balance:** `orders.place_refill` (0026)
- It reads the balance via `refill_room` and then posts, with no lock on the shop.
- `catalog.lock_skus` only serialises orders for the same SKUs.
- Example: two ₹8,000 refills of different products, clicked together on a ₹10,000 balance, leave **−₹6,000**.
- The same race also lets two refills together pass the free-limit check.

**Wallet:** `engage.spend` (`0029:74`) has the same race on the wallet. For example, two AI actions at once on a nearly empty wallet.

**Fix:** `pg_advisory_xact_lock(hashtext('shop:'||org))` (or `select … for update` on the organisation row) at the start of `place_refill`, `place_refill_like` and `engage.spend`.

### S6 — Online rates are read when the order is settled, not locked on the order
`0028_territory_pricing.sql:276, 292, 303`.

**What is wrong**
- The cut (including a negotiated cut), the own-goods service charge, the referral % and the rider earning are read from the current settings when the order settles.
- PRD 17.2 says rates are locked on each order.
- Example: an order delivered at a 15% cut that settles after QAPDA agrees 10% with that shop pays out at 10%.

**Fix:** store the rates on `b2c.orders` in `place_order`.

### S7 — Second approval for large payouts is not enforced (PRD 20.5)
`settle.mark_paid`.
- The TypeScript plan has `needsSecondApproval`, but the database lets one staff member mark any amount paid.
- Decision 0017 §6 admits this. It must be in place before live payouts.

---

## Notes (no change needed to merge; track)

1. **Anonymous access is wider than "bot only".**
   - `anon` can also run `b2c.nearby`, `b2c.nearby_own`, `b2c.delivery_fee`, `b2c.terms` (0023:447, 0027:251) and `config.switch_on`.
   - All are read-only and post no money.
   - But `b2c.terms` shows the public QAPDA's online cut and rider pay. Narrow it if that is not intended.
2. **A 100% refill margin breaks refills.**
   - `set_refill_margin` allows up to 100% (`0011:96`).
   - At 100% the refill price is ₹0, and the posting fails because journal lines must be > 0.
   - Cap the margin below 100%, or skip the zero line.
3. **Late gateway confirmations.**
   - After a refill, due or online order is cancelled, a late capture is refused because the payment was voided.
   - With the live gateway the customer will have paid, so a gateway refund step is needed.
   - POS (`0017:389`) instead posts money for a cancelled bill whose pieces may have been sold again; staff follow up.
4. **The gateway fee rate is read at capture, not at start.** A fee change between the two moves the amount.
5. **Return request at the 12-hour edge.** A return requested in the same instant `b2c.settle_due` runs could be refunded after the sale is settled (`request_return` does not update the order row). This is rare. Fix by settling only orders older than the window plus a margin.
6. **Pieces reported missing from a return box are never closed at day 30** (their status stays `returned`), so the brand is paid only when the discrepancy is decided. Make sure the decision posts.
7. **The exit refund rounds down to the paisa** (half of an odd paise amount). This matches `feeRefund` in TypeScript.
8. **`ai_run` fails if staff set an image rate to ₹0** (it tries to post a ₹0 refund line).

## What is on branch `review/money-pr2`
- `supabase/migrations/0033_settlement_run_once.sql`: fixes for B1 and B2. This is itself money code and needs its own fresh review.
- `db/tests/checks_0033.sql`: checks for the fix.
- `core/ledger/src/client.ts`: the new `void` status and `voidStatement`.
- Updates to `specs/ledger/SPEC.md` and `specs/ledger/CHANGELOG.md`.
- This report.

`pnpm test`, `pnpm typecheck` and `pnpm db:test` all pass with the fix. No PR was opened, and nothing was pushed to the PR branch.

---

## Addendum: commit `2eafece` (migration 0032, decision 0025: acceptance timer, decline, re-routing)

This commit landed on the PR branch during the review. It posts no new ledger entries. Its two money-relevant paths:

**A1 (should-fix, needs Param): taking away the referral share when the home shop missed the order contradicts the PRD as written.**
- Where: `0032_routing_suggestions_summary.sql`, `b2c.reroute` (`home_shop_id = null`).
- PRD 19.6 row 3 lists "does not accept in time" as one of the ways an order goes to another shop. Row 4 then pays the home shop the 3% share "on orders from his territory fulfilled by another franchisee", with no exception.
- So, by the PRD as written, the home shop still earns the 3% even when it timed out or declined. Decision 0025 §3 reverses that and itself asks Param to confirm.
- Example: a ₹2,000 order from the home shop's territory, which it lets time out. Today the home shop gets ₹0; by the PRD's wording it gets ₹60, taken from the fulfilling shop's payout.
- CLAUDE.md rule 9: do not invent a rule. Until Param decides, either keep the PRD wording or keep this switched off.
- How it works now: it reads correctly (only the shop that missed loses it, and the share is never paid twice).

**A2 (note): declining an order ends in a correct, single full refund.**
- `b2c.decline` → `b2c.cancel` → `reversal` with key `b2c-refund:<order>`. It is posted once, and S4 applies to it (the gateway fee).
- `decline` reads the order without `for update` before `reroute` locks it. Suppose a second cashier accepts the order in between. Then `reroute` returns null, and `decline` goes on to **cancel and refund an order that was just accepted**.
- No money is posted twice, but a good order is lost. Fix: `select … for update` in `decline` and re-check `status = 'placed'` after `reroute`.

**A3 (note): an escalated order holds the customer's money until someone acts.**
- When no shop can take a timed-out order, it stays "placed" with the customer's money held (`escalated_at`).
- Admin should chase or cancel these within a set time.

**A4 (note, pre-existing in 0028): the 20% floor on the referral share is not enforced.**
- PRD 19.6 says the referral share must never take the fulfilling shop's margin below the 20% floor; `b2c.settle_due` always takes the full 3%.
- Param to say how the floor is measured online (for example, MRP − cut − gateway fee − refill price).

**Numbering:** the proposed fix on this branch is now migration **0033** (with checks in `checks_0033.sql`), rebased onto `2eafece`. All checks pass.

---

## Param's answers (27 Nov 2026) and what they mean for the code

| # | Param said | What has to change (build session) |
|---|---|---|
| S1 | The fee is not used up until the shop's return period has passed; it sits in the bank. Returned goods go back to the brand. | The fee is **reserved** for the brand cost of every fee-funded piece still inside its 30 days. An exit refund and a due recovery may take only the unreserved part. Anything a recovery cannot cover stays a due, and Refill stays blocked. `franchisee_fee_held` must never go below zero. |
| S2 | Refill pieces can also be replaced or returned within 30 days. | A refill piece sent back must undo **refill money**, not fee money. Replace: the replacement piece keeps the refill funding (stock clearing, not the fee). Exit: the refund comes from the refill payment, not from the fee. **Amount still to confirm — see below.** |
| S3 | QAPDA pays the gateway fee. | On refills, due payments and wallet top-ups, the shop or brand is credited the full amount, and the fee is booked as QAPDA's cost (`debit gateway_fees`, `debit escrow_cash` net). Online sales and POS UPI/card sales keep the PRD rule (the retailer bears the fee) unless Param says otherwise. |
| A1 / A4 | The referral share is removed from the business model entirely. | Remove the `referral_share` posting from `b2c.settle_due`, the reroute rule that nulls `home_shop_id` for it, `referralShare` in `core/ledger/src/postings.ts`, and the referral setting. Update PRD 19.6, 17.4 and 20.1, CLAUDE.md, the specs and decisions 0023 and 0025. Territory routing (the home shop gets the order first) stays. |

**Still open (one question):** when a refill piece is returned on exit, does the shop get back what it paid for the refill (for example ₹600 on an MRP ₹1,000 piece, with QAPDA's ₹200 share reversed), or half the MRP (₹500)? The reviewer recommends the refill price paid, so that the books close cleanly.

Also unanswered: whether "QAPDA pays the gateway fee" should cover online and POS sales too. Until Param decides, the PRD rule stays.
