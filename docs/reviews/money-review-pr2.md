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

## Follow-up by the build session (27 Nov 2026)
- **B1, B2:** the reviewer's fix is on the PR branch as migration **0034** (renumbered: 0033 was taken by offline POS),
  checks `checks_0034.sql`. Admin → Settlements gains "Cancel statement".
- **Migration 0035** (needs its own fresh review): S3 gateway fee booked for refill / due / wallet payments (QAPDA bears
  it, as before — Param to confirm); S4 cancelled online order refunds the full total from escrow; S5 one
  balance-spending action per shop and per wallet at a time; A1 home shop keeps the referral share (PRD wording) until
  Param decides; A2 decline locks the order.
- **Open for Param (no code until he decides):** S1 (fee spent twice — what an exiting shop gets when the fee is short),
  S2 (replace / refund of refilled pieces), S3 (who bears gateway fees on refills, dues, recharges), A1 (referral when the
  home shop missed), A4 (how the 20% floor is measured online).
- **Before live money:** S6 (lock online rates on the order), S7 (second approval for large payouts), notes 1–8.

---

## Re-review of 0034 / 0035 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote neither migration. Reviewed at PR head `39ff7c7`; then also `cd2947f` (migration 0036, decision 0027), which landed during the review. Also checked 0033.
My fix was first numbered 0036; it is now **0037**, because the build session took 0036.

**How it was checked**
- `pnpm test`: 135 passed. `pnpm typecheck`: clean. `pnpm db:test`: all checks pass, before and after the fix below.
- Every race was reproduced with two `psql` sessions against a throwaway local Postgres (all migrations + fixtures).
  Nothing was run against qapda-qa.

### Verdict: **OK after fixes.** R1 and R2 below must be fixed before merge. The fix is migration 0037 on branch `review/money-pr2-fixes`.

### What the two migrations get right (checked, no change needed)

| Finding | Fixed? | Evidence |
|---|---|---|
| B1 day-30 close twice | Yes | Two sessions closed the same 17 pieces (₹2,020 brand cost). The second waited, then closed **0**; brand credited once. |
| B2 weekly run re-counting open statements | Yes for payouts | Second run makes no new payout; `mark_paid` refuses a payout above the balance; `void_statement` posts no money and voids an open gateway payment. **The due side is not closed: see R1.** |
| S3 gateway fee on refill / due / wallet | Yes | ₹1,560 refill → escrow +₹1,528.80, `gateway_fees` +₹31.20. ₹1,000 recharge → ₹980 / ₹20. ₹50 due → ₹49 / ₹1. Same lines as `gatewayFee` in `core/ledger/src/postings.ts`. Key `gw-fee:<payment>` is unique and posted once (capture locks the payment and returns early if it is already captured). POS and online orders are not double-charged (they still book the fee themselves). |
| S4 cancel books full refund | Yes | ₹340 order cancelled: collections_pending nets 0, escrow −₹6.80, `gateway_fees` keeps ₹6.80 as QAPDA's cost. |
| S5 refill-from-balance race | Yes | Balance ₹1,124, two ₹780 refills at once: the second waited, then was refused ("balance is ₹344"). The free-limit check is now serialised too. |
| S5 wallet race | Yes | Wallet ₹994, two ₹596.40 AI charges at once: the second was refused; wallet ended at ₹397.60. |
| `*_unlocked` grants | Yes | `place_refill_unlocked` and `place_refill_like_unlocked` can be run by `service_role` only, not `authenticated` or `anon`. `place_replace` and `place_upgrade` now call the locking wrapper (checks_0021 / 0026 pass after 0035). |
| A2 decline vs accept | Yes | `decline` and `accept` both lock the order row (`for update`) before they read its status. So whichever runs second sees the other's result and is refused. |
| A1 referral share | Restores the PRD wording | This does not decide anything for Param: it is the default the first report recommended. `specs/b2c/SPEC.md:38` still said the opposite; that line is corrected on this branch. |
| 0033 offline POS | Posts no money | No `post_entry`. The cash path goes `create_sale` → `complete_sale` and only marks stock as sold. |

S3 books the fee as QAPDA's cost. That is how it already worked (QAPDA was bearing it without it showing in the books), so it does not decide "who bears it" for Param.

### Migration 0036: QAPDA pays the gateway fee on every payment (decision 0027)

**It posts what the decision says. No change is needed.**
- `pos.payment_captured`: a ₹300 card sale credits the shop **₹300**, puts ₹294 in escrow, and books ₹6 to `gateway_fees`. This matches the new `posDigitalPayment`.
- `b2c.settle_due`: compared line by line with the 0028 version, the only change is that the fee is no longer taken from the shop's share. All the rest (offers, own goods, referral, delivery) is identical. For example, a ₹900 order credits the shop ₹765 (₹900 − 15% cut), and the ₹18.40 fee booked at payment stays QAPDA's cost. This matches `splitOnlineSale` and `onlineSale`.
- Every entry balances. Idempotency keys are unchanged. Grants are unchanged (`create or replace` keeps them).
- Earlier versions of `settle_due` that still recover the fee (0025, 0027, 0028) are all replaced by 0036.

**It answers S3** (who bears the gateway fee) and goes further: the fee on online and POS sales also moves from the shop to QAPDA.
- It also changes a key business rule in CLAUDE.md and the PRD.
- Decision 0027 quotes Param from the build session. I cannot see that session, so **Param should confirm the wording of decision 0027 before merge** (CLAUDE.md: "do not change without Param").
- **Confirmed by Param on 27 Nov 2026 in the review session: "Yes, I confirm decision 0027 — QAPDA pays the fee."**

**Business effect to know**
- The fee is about 2% of every online and UPI/card payment, delivery fee included.
- It now comes out of QAPDA's 15% cut, leaving about 13%.
- On orders where an offer already uses up the cut (a negative cut), QAPDA's loss grows by the fee.

**Nit:** `onlineSale` / `splitOnlineSale` still take a `gatewayFee` argument that no longer affects the split.

### Findings

#### R1: must fix. A stale due can still take money from the shop's fee and then be paid back out as cash. This is the half of B2 that is still open.
`0034_settlement_run_once.sql:44-51` (`run_week`), `0022_settlement.sql:158` (`pay_due`), `:186` (`recover_due`).

**What is wrong**
- `run_week` nets open statements in both directions.
- But a due is never checked again once it exists. `recover_due` and `pay_due` charge the full due even when the shop's balance has since turned positive.
- A payout that has become stale (the balance fell below it) makes the next run issue a due for the gap, instead of leaving the payout to be refused.

**Example**
1. A shop owes ₹3,000, so run 1 issues a ₹3,000 due.
2. ₹5,000 of online sales come in. QAPDA now owes the shop ₹2,000.
3. Run 2 issues a **₹5,000** payout (₹2,000 + the stale ₹3,000).
4. After 3 days, staff press "Recover": **₹3,000 is taken from the fee**.
5. The ₹5,000 payout now passes the balance check and is paid in cash.
6. Result: the shop's fee is ₹3,000 short (money day 30 still needs, see S1), and the shop got it as cash.

**Seen in the test data:** shop F was owed ₹3.44 net, but it had an open ₹1,124 payout and an open ₹780 due at the same time. `recover_due` took ₹780 from F's fee, and the ₹1,124 payout then became payable.

**Fix (0037)**
- A run never makes a payout bigger than the current balance, or a due bigger than the current debt.
- `pay_due` and `recover_due` refuse a due that the current balance no longer shows. Staff cancel it ("Cancel statement"), and the next run counts afresh. This is the same rule 0034 gave `mark_paid`.

#### R2: must fix. A payout marked paid at the same moment as a refill paid from the balance: both go through.
`0034_settlement_run_once.sql:58-69` (`mark_paid`) against `0035_money_review_fixes.sql:163` (`place_refill`).

**What is wrong**
- `mark_paid` locks the statement row, but not the shop's balance.
- So a refill from the balance and a payout can both read the old balance.

**Reproduced in two sessions**
- The balance was ₹1,124, with an open ₹1,124 payout.
- The shop placed a ₹780 refill from its balance while staff marked the payout paid.
- Both succeeded, and the balance ended at **−₹780**.
- QAPDA paid out ₹1,124 in cash and also gave ₹780 of goods against the same money.

**Fix (0037):** `mark_paid` and `recover_due` take the same per-shop lock (`shop-balance:<org>`) as `place_refill`.
- Re-run after the fix: the payout waited for the refill, then was refused. Balance ₹344.
- Lock order is safe: the refill never locks statement rows.

#### N1: nit, fixed in 0037. The new `orders.place_refill` wrapper could be run by PUBLIC.
`0035:163-176`. Migration 0020 had removed that permission. `anon` has no access to the `orders` schema, so nobody could actually reach it. Fixed with `revoke … from public`.

#### Notes (no change needed to merge)
1. **`b2c.decline` can be run by PUBLIC** (0032; `anon` can reach the `b2c` schema). It refuses anyone who is not the shop (`can_act`) and posts no money. Tidy it up later.
2. **`run_week(cutoff)` with a past cutoff** compares against statements made later. The admin app always passes now(). With 0037's caps, it can no longer pay out or charge too much.
3. **Cancelling a due that has a gateway payment in progress** voids that payment, so a late capture is then refused. The customer would have paid: the live gateway needs a refund step (earlier note 3).
4. Locks use `hashtext`. If two different keys happen to give the same number, two unrelated actions just wait for each other. That is harmless.

### What is on branch `review/money-pr2-fixes`
- `supabase/migrations/0037_settlement_balance_rechecks.sql`: R1, R2, N1. This is money code too and needs its own fresh review.
- `db/tests/checks_0037.sql`: fails on the PR head and passes with 0037. R2 needs two sessions and was tested by hand, as above.
- `specs/ledger/SPEC.md`, `specs/ledger/CHANGELOG.md`, and `specs/b2c/SPEC.md:38` (the A1 wording).
- No PR was opened, and nothing was pushed to `claude/keen-tesla-679xam`.

Still open for Param: S1, S2, A1, A4. S3 is answered by decision 0027, which Param confirmed on 27 Nov 2026. Before live money: S6, S7.

---

## Fresh review of 0037 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer did not write 0037. Reviewed `supabase/migrations/0037_settlement_balance_rechecks.sql` and `db/tests/checks_0037.sql`
at `b693ba2` on `review/money-pr2-fixes`, against the earlier versions in 0022, 0034 and 0035.

**How it was checked**
- `pnpm test`: 135 passed. `pnpm typecheck`: clean. `pnpm db:test`: all checks pass, before and after the fix below.
- Races reproduced with two `psql` sessions against a throwaway local Postgres (all migrations + fixtures). Nothing was run against qapda-qa.

### Verdict: **OK after fixes.** 0037 closes R1, R2 and N1, but its R1 refusal is too strict and creates a new problem (F1). The fix is migration **0038** on branch `review/money-0037-fixes`. 0038 is money code too, so it needs its own short fresh review before merge.

### What 0037 gets right (checked, no change needed)

| Finding | Closed? | Evidence |
|---|---|---|
| R1 run makes a payout from a stale due | Yes | ₹5 due, then ₹8 of sales (QAPDA owes ₹3): run 2 makes a **₹3** payout, not ₹8. Recovering the ₹5 due is refused, and the fee is untouched (checks_0037). |
| R1 run makes a due from a stale payout | Yes | ₹3 payout, then the balance falls to −₹10: run 3 makes a **₹10** due, not ₹13. The ₹3 payout is refused at "Mark paid". |
| R1 the review's own example | Yes | ₹3,000 due, ₹5,000 of sales: the payout is capped at ₹2,000, and the ₹3,000 due can no longer be recovered from the fee. |
| R2 payout vs refill from the balance | Yes | Balance ₹1,124, open ₹1,124 payout. Session A placed a ₹780 refill from the balance and held it for 4 s. Session B's "Mark paid" **waited 2.5 s**, then was refused. Balance ₹344, payout still open. |
| R2 reverse order | Yes | A marked the ₹1,124 payout paid and held it; B's ₹780 refill waited, then was refused ("balance is ₹0.00"). |
| Lock key | Same | `'shop-balance:' \|\| uuid` in `mark_paid` / `recover_due` and in `orders.place_refill` / `place_refill_like` (0035): the same text, so the same lock. |
| Deadlock | None | `mark_paid` and `recover_due` lock the statement row (`for update`), then the shop lock. Only `place_refill` and `place_refill_like` take the shop lock, and they never lock statement rows (`refill_blocked` only reads). Two statements of one shop each lock their own row, then queue on the shop lock: no cycle. `run_week` takes only its own lock. |
| Payout vs weekly run at the same moment | Safe | The run can count a payout as still open while it is being paid, and so issue a second payout. That payout is then refused at "Mark paid", because the balance is re-checked under the lock. The same holds for dues. |
| Brands and riders | No change | The same lock is taken on the brand's or rider's own organisation. Nothing else takes it, so it is harmless. Dues are for shops only, as before. |
| Every entry balances; no new entries | Yes | 0037 adds no posting kinds. The `payout` and `due_recovered_from_fee` lines and their keys are the same as in 0022 and 0034. |
| N1 | Yes | `orders.place_refill` can be run by `authenticated` and `service_role` only. The other grants on `run_week`, `mark_paid`, `pay_due`, `recover_due`, `void_statement` and `due_paid` are unchanged (checked in `pg_proc.proacl`). |
| Spec and changelog (rule 2) | Yes | `specs/ledger/SPEC.md:48-51` and `CHANGELOG.md:45-49`. |

### Findings

#### F1: must fix. Once a due has shrunk, the shop cannot pay it, staff cannot recover it, and Refill stays blocked.
`0037_settlement_balance_rechecks.sql:59` (`pay_due`) and `:79` (`recover_due`).

**What is wrong**
- 0037 refuses a due as soon as the shop owes less than the due, not only when it owes nothing.
- Online sales and UPI/card sales credit the shop's balance all the time. So a due usually shrinks within its 3 days.

**Reproduced**
1. Shop F owes ₹3,000, and the weekly run makes a ₹3,000 due.
2. One ₹100 online sale comes in, so F now owes ₹2,900. Then the due date passes.
3. Refill is **blocked** (`refill_blocked = true`).
4. The shop presses "Pay" and is refused ("QAPDA will send a new statement"). Nothing sends one.
5. Staff press "Recover from fee" and are refused.
6. Staff must notice, cancel the due and run the settlement again. The new ₹2,900 due then gets a **fresh 3 days**, and Refill opens again.

**What this costs**
- An active shop is stuck with Refill blocked until staff step in.
- After every cancel, the shop gets another 3 days, so a shop with steady online sales is never recovered from.
- Also: before its due date, an open due has no "Cancel statement" button in Admin. It appears only next to "Recover from fee" (`apps/admin/app/settlements/page.tsx:57`).

**Fix (0038)**
- `pay_due` and `recover_due` now charge **the smaller of the due and what the shop owes now**.
- Only a due the shop no longer owes anything on is refused; staff cancel that one.
- The R1 protection is kept: no more than the current debt is ever taken from the fee or charged.
- Example: on the ₹3,000 due above, recovery takes ₹2,900. The fee goes down by ₹2,900, the balance is back to ₹0, and Refill opens.
- With two open dues (₹30 and ₹20) and ₹25 owed: the first recovery takes ₹25, and the second is refused. The fee never goes past the debt.
- The shop paying: on a ₹30 due where it now owes ₹20, the payment is **₹20**, and capturing it brings the balance to ₹0 ("Paid by the shop").
- Store OS "My money" now shows the amount actually charged (`payDue` returns `amount_paise`).
- No new business rule: under PRD 20.4 the due is what the balance owes. A status of `recovered` now means everything still owed on the due was recovered; `recovered_paise` shows how much.
- `db/tests/checks_0038.sql` fails on 0037 and passes with 0038.

#### Notes (no change needed to merge)
1. **A due recovered while the shop's UPI payment is still open.** If the shop started paying and the money arrives after staff recovered the due, `due_paid` still posts it (0022, not new). The shop has then paid twice, from the fee and in cash. It is not lost: the next run pays the surplus back. But the fee stays short until the shop tops it up (S1). Param may prefer a gateway refund here. With the live gateway, note 3 of the re-review applies.
2. **`part_recovered` dues** are skipped by the next run's netting, so the run makes a new due for the rest. That due is recovered from what is left of the fee, and Refill stays blocked while the balance is negative. This works as intended; 0037 and 0038 do not change it.
3. **`pay_due` does not take the shop lock.** It posts nothing. The capture posts what was actually paid, so a sale in between can only make the shop overpay slightly, and the next payout returns it.

### For Param (rule 9): nothing new to decide
0038 follows the PRD rule that a due is the negative balance. Optional: say whether a payment that arrives after a fee recovery should be refunded at once (note 1) instead of returned in the next weekly payout.

### What is on branch `review/money-0037-fixes`
- `supabase/migrations/0038_due_capped_at_debt.sql` and `db/tests/checks_0038.sql`: F1. This is money code: it needs its own fresh review.
- `core/ledger/src/client.ts` (`payDue` type) and `apps/store-os/app/money.tsx` (shows the amount charged).
- `specs/ledger/SPEC.md`, `specs/ledger/CHANGELOG.md`, `specs/store-os/CHANGELOG.md`; this report.
- No PR was opened. Nothing was pushed to `claude/keen-tesla-679xam` or `review/money-pr2-fixes`.
