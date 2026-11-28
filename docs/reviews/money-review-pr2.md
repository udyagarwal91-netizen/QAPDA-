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

Still open for Param: S1, S2, A1, A4. S3 is answered by decision 0027; Param should confirm it. Before live money: S6, S7.

---

## Review of 0037 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote neither 0037 nor its checks. Reviewed at PR head `cccaaaa`: `supabase/migrations/0037_settlement_balance_rechecks.sql`
and `db/tests/checks_0037.sql`, against 0022, 0034, 0035 and 0036.

**How it was checked**
- `pnpm test`: 135 passed. `pnpm typecheck`: clean (after `pnpm install` re-linked `@qapda/engage`). `pnpm db:test`: all checks pass, with 0037 and with 0039 below.
- Two throwaway local Postgres databases with all fixtures: one stopped at 0036 ("before"), one with 0037 ("after").
  R1 was replayed step by step in one session, and R2 with two `psql` sessions at the same moment. Nothing was run against qapda-qa.

### Verdict: **OK after fixes.** F1 must be fixed before merge (migration 0039 on branch `review/money-pr2-0037`). F2 must be in place before the first real payout.

### R1 and R2 are closed in the database

| | Before 0037 | With 0037 |
|---|---|---|
| **R1** Shop owes ₹3,000 (due issued). ₹5,000 of online sales come in. Run 2, then "Recover", then "Mark paid". | Run 2 issues a **₹5,000** payout. Recover takes **₹3,000 from the fee** (₹29,680 → ₹26,680). The ₹5,000 is then marked paid. | Run 2 issues a **₹2,000** payout. Recover is **refused**, and the fee stays at ₹29,680. The ₹2,000 is paid, and the balance ends at ₹0. |
| **R2** Balance ₹1,124, open ₹1,124 payout. The shop refills ₹780 from its balance while staff mark the payout paid. | Both go through. The balance ends at **−₹780**. | The payout waits for the refill, then is **refused**. The balance ends at ₹344. |

`pay_due` also refuses a stale due (checks_0037).

### What else was checked (no change needed)

| Check | Result |
|---|---|
| Entries balance; accounts and signs | 0037 adds no new entry. `payout` (debit `<party>_payable`, credit `escrow_cash`) and `due_recovered_from_fee` (debit `franchisee_fee_held`, credit `franchisee_payable`) are the same two-line entries as in 0022/0034. Both lines carry the same amount. |
| Idempotency keys | Unchanged: `payout:<statement>` and `recover:<statement>`. There is one of each per statement, and the statement row lock plus the `status = 'open'` check stop a second post. |
| Grants | ACLs are identical before and after on `run_week`, `mark_paid`, `pay_due` and `recover_due` (`authenticated`, `service_role`). `orders.place_refill` loses PUBLIC and keeps `authenticated`. |
| Locks (deadlock) | `mark_paid` and `recover_due` lock the statement row first, then `shop-balance:<org>`. The refill paths (`place_refill`, `place_refill_like`) take `shop-balance` only and never lock a statement row (`refill_blocked` reads statements without locking). `run_week` takes only its own lock. `payments.capture` → `due_paid` locks payment, then statement, and never `shop-balance`. The day-30 lock and the wallet lock are never held together with any of these. **0037 adds no lock cycle.** |
| Decisions 0026 / 0027 | Untouched. 0037 does not touch POS, `settle_due` or any gateway-fee line. |

### Findings

#### F1: must fix (fixed in 0039). A stale open due makes every weekly run issue another payout for the same money
`0037_settlement_balance_rechecks.sql:22-29` (`run_week`).

**What is wrong**
- 0037 still nets open payouts against open dues.
- A due that is now stale (the balance has turned positive) is refused at payment time, as intended. But it keeps counting as "money QAPDA has already charged", so the run adds it back as a new payout.

**Example (reproduced)**
1. The shop owes ₹3,000, so run 1 issues a ₹3,000 due.
2. ₹5,000 of online sales come in. QAPDA now owes the shop ₹2,000. Run 2 issues a ₹2,000 payout. So far, correct.
3. Staff have not yet cancelled the stale due. Run 3 (next week, nothing changed) issues **another ₹2,000 payout**, and so does every week after that.
4. The database refuses the second "Mark paid". But staff make the bank transfer *before* they record it, so ₹2,000 can leave the bank twice, and the books have no way to record the second transfer.

The same happens in the other direction: a stale open payout inflates the next due. 0037's cap keeps this within the debt, but it still repeats every week.

**Fix (0039):** a run counts only open statements in the same direction as the balance.
- If QAPDA owes the shop: new payout = balance − open payouts.
- If the shop owes: new due = debt − open dues.
- A statement in the other direction is stale by definition (0037 refuses it), so it is left for staff to void.

`checks_0039.sql` fails on the PR head ("a second run issued another payout for the same ₹20") and passes with 0039. checks_0037, R1 and R2 were re-run with 0039 and are still closed.

#### F2: should fix before the first real payout. R2 is closed in the books, but not in the real payout process
`0037:49-52` (`mark_paid`).

**What is wrong**
- "Mark paid" records a bank transfer that staff have already made (they type in its UTR).
- If the shop refills from its balance between the weekly run and that click, 0037 now correctly refuses the click. But the money has already left.

**Example:** balance ₹1,124, open payout ₹1,124.
1. Staff transfer ₹1,124 from the bank.
2. Meanwhile the shop refills ₹780 from its balance.
3. Staff press "Mark paid", and it is refused.
4. The bank is down ₹1,124, the books show no payout and say QAPDA still owes ₹344, and the ₹780 is lent to the shop with no due behind it.

The first report listed this as a follow-up ("refill-from-balance should also subtract open payouts").

**Fix (recommended, no business-rule change):** add a "Start payout" step before the bank transfer.
- Under the shop lock, it re-checks the balance and marks the statement `processing`.
- Refill-from-balance then spends only balance − processing payouts.
- "Mark paid" records the UTR, and "Cancel" releases the money.
- The shop can keep spending its balance until staff actually begin paying. This is also the shape RazorpayX needs (initiate, then confirm).

**Alternative:** subtract *all* open payouts from refill-from-balance. This is simpler, but the shop could not spend a week's earnings until they are paid out. That is a product choice for Param.

Not done on this branch: it needs a new statement status and an Admin screen change.

#### Notes (no change needed to merge)
1. **`run_week` reads all balances once, at the start.** A payout marked paid, or a refill made, while a run is in progress can leave a payout statement that the balance no longer covers. `mark_paid` refuses it, so the books stay right; the F2 caveat applies. This is rare (a run takes a second).
2. **A due larger than the current debt is refused, not reduced.** Staff void it and run again. With 0039 the run does not reissue while the old due is still open, so the order is: void, then run. Admin could label such dues "stale".
3. **`pay_due` checks only when the shop starts paying.** If the balance moves before the gateway confirms, the shop can pay more than it owes. The extra comes back on the next payout. The only cost is the gateway fee, which QAPDA bears (decision 0027).
4. **Pre-existing (0022), not from 0037: a possible deadlock.** `pay_due` (statement → old payment) can deadlock with a late capture of that old payment (payment → statement). Postgres aborts one of them and the gateway webhook retries; no money is posted wrongly.
5. `mark_paid` also takes `shop-balance:<org>` for brand and rider payouts. This is harmless.

### What is on branch `review/money-pr2-0037`
- `supabase/migrations/0039_settlement_stale_statement_cover.sql`: F1. (First numbered 0038, then 0039. The build session has since taken both numbers (`3038bc3`, `7386698`), so give it the next free number when it is taken into the PR. It replaces only `settle.run_week`, which neither of those migrations changes.) It posts no money, but it is settlement code and needs its own fresh review.
- `db/tests/checks_0039.sql`: fails on the PR head and passes with 0039.
- `specs/ledger/SPEC.md` and `specs/ledger/CHANGELOG.md`.
- No PR was opened, and nothing was pushed to `claude/keen-tesla-679xam`.

Still open for Param (not reopened here): S1, S2, A1, A4, and confirming the wording of decision 0027. Before live money: S6, S7, F2.

---

## Review of 0038 / 0039 / 0043 / 0044 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of these migrations, their checks or the decision notes. Reviewed at PR head `d92888f`:
`0038_fee_reserve_refill_returns.sql` (decision 0028), `0039_locked_rates_payout_approval.sql` (decision 0029),
`0043_settlement_stale_statement_cover.sql` (an earlier reviewer's F1 fix), `0044_start_payout.sql` (decision 0033),
and `0040`–`0042` for money. Param's decisions 0027 and 0028 were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass, on the PR head and with 0045 below).
- A throwaway local Postgres with all migrations and every existing check as fixtures. G1–G3 were reproduced there step
  by step; the Start payout / refill race was run with two `psql` sessions. Nothing was run against qapda-qa.
- Every posting was compared with `core/ledger/src/postings.ts` (`feeRefund`, `refillReturned`, `refillPaid`) and with
  decisions 0027–0029 and 0033 and the CLAUDE.md key business rules.

### Verdict

| Migration | Verdict |
|---|---|
| 0038 fee reserve, refill returns, no referral | **OK after fixes**: G1 must be fixed; G2 should be fixed (Param to confirm one line) |
| 0039 locked online rates, second approval | **OK to merge** (notes N4–N6) |
| 0043 statement cover in its own direction | **OK to merge** (0044 re-creates `run_week` with the same rule plus started payouts) |
| 0044 Start payout → Mark paid | **OK after fixes**: G3 must be fixed |
| 0040, 0041, 0042 | Post no money (no `post_entry`; 0042's `place_order` differs from 0028's only in putting the customer's chosen shop first) |

**Overall: OK after fixes.** The fixes are migration **0045** on branch `review/money-pr2-0044`
(`db/tests/checks_0045.sql` fails on the PR head and passes with 0045). 0045 is money code and needs its own fresh review.

### What is right (checked, no change needed)

| Check | Result |
|---|---|
| Entries balance; accounts and signs | Day-30 close: credit `brand_payable` = debits of `stock_clearing` + `franchisee_fee_held` + `franchisee_payable` (each line only if > 0). Exit refund: `fee_refund` debit fee held / credit payable. Refill returned: credit payable (refill price), debit stock clearing (brand rate), QAPDA's share debited (or credited when it was negative, decision 0007). All balance. |
| Matches `postings.ts` | `feeRefund` = min(⌊MRP/2⌋, max(fee held − reserve, 0)) — same as SQL `least(fee_mrp / 2, fee_free)`. `refillReturned` — same three lines and signs. |
| Business rules (decision 0028, CLAUDE.md) | Fee never goes below zero (day-30 shortfall → `franchisee_payable`, i.e. a due). Exit refund and due recovery use only the free fee. Refill pieces: replace keeps the refill money; exit refunds the refill price paid. Referral share removed: `settle_due` is 0036's version minus the referral lines, nothing else changed. |
| Idempotency keys | `day30:<run>:<brand>:<shop>:<kind>`, `return-refund:<return>`, `return-refill:<return>` (separate keys, posted once: the return row is locked and must be `sent`), `recover:<statement>`, `payout:<statement>`. Unique. |
| Locks / deadlock | Only `run_day30` holds more than one `shop-balance` lock, and only one day-30 run exists at a time (its own lock). Every other path takes at most one row lock (statement or return) and then one `shop-balance` lock; refill takes only `shop-balance`. The wallet lock and `run_week` lock are never combined with these. No lock cycle. |
| Race: Start payout vs refill from balance | Two sessions: the refill waited for "Start payout" to commit, then was refused ("Part of your balance (₹1,000.00) is being paid to your bank"). |
| Reserve and return boxes | Pieces in a return box stay reserved until the brand receives the box; replace- and upgrade-origin pieces are reserved at their full brand rate. Two returns of the same shop are serialised by `shop-balance`. |
| 0039 locked rates | Trigger fills cut, service charge and rider pay on insert and on re-route; `settle_due` uses them; apps cannot update `b2c.orders` (select only). |
| 0039 / 0044 second approval | Above the threshold a payout needs an approver, and a different person must start it (before the money moves). |
| Grants | New helpers (`piece_cost`, `open_pieces`, `pieces_origin`, `fee_reserved`, `fee_free`, `refill_money_free`, `processing_paise`, `lock_rates`) are not callable by apps. |

### Findings

#### G1 — must fix. A replacement piece can spend the money of refill goods not yet delivered; QAPDA then pays that brand cost
`0038_fee_reserve_refill_returns.sql:51-56` (`settle.refill_money_free`), used at `:79`.

**What is wrong**
- "Left-over refill money" is worked out as stock clearing − brand cost of refill pieces the shop **holds**.
- But stock clearing also holds the money of refill pieces that are paid for and still packed or on the way.
- So when a replacement piece reaches day 30, it is paid from that money instead of from the fee.
- When the undelivered refill pieces reach day 30 themselves, stock clearing goes **negative**: QAPDA pays their brand.
- The fee keeps money it should have paid, and shows it as free, so an exit refund or a due recovery can hand it out.

**Example**
1. A shop has paid for a refill whose brand cost is ₹8,000; the goods are on the way.
2. Replacement pieces with a brand cost of ₹5,000 reach day 30. They are paid from the ₹8,000 refill money; the fee is untouched.
3. The refill goods arrive and reach day 30: ₹8,000 is taken from stock clearing, which ends at **−₹5,000**.
4. The fee still holds the ₹5,000 the replacement pieces should have used, and it shows as free. On exit it is refunded.
5. **QAPDA is out ₹5,000.**

**Reproduced** at ₹120 brand cost: stock clearing ended at −₹120 and the fee held all ₹10,000.

**Fix (0045)**
- Count the left-over exactly: the brand cost of refill pieces the brand accepted in a **Replace** return
  (`orders.returns.refill_left_paise`), less what day-30 closes have already used (`settle.refill_money_uses`).
- Existing data is backfilled.

#### G2 — should fix (Param to confirm one line). The fee reserve misses fee-funded goods ordered or on the way
`0038:24-30` (`inventory.open_pieces`: only pieces already received), `:40-45` (`settle.fee_reserved`).

**What is wrong**
- Pieces count toward the reserve only once the shop has received them.
- So fee-funded goods that are ordered or on the way are not reserved. This covers first stock not yet delivered, an
  upgrade order, and a replacement order after the slow pieces were accepted back.
- A due recovery can then take the fee money those goods' brands are owed. At day 30 the fee is short, and the
  shortfall comes back as a new due.
- The fee never goes negative (0038's backstop works), but QAPDA is again unsecured, which is the S1 problem.

**Example**
1. A shop upgrades: a ₹30,000 top-up goes into the fee, and ₹60,000 MRP of upgrade goods (₹30,000 brand cost) are dispatched.
2. While they are on the way, an ₹8,000 overdue due is "recovered" from the fee.
3. At day 30 the upgrade goods' brand cost is ₹30,000, but the fee has only ₹22,000 left.
4. **₹8,000 becomes a due again, with nothing behind it.**

**Reproduced** at ₹120: the recovery took ₹120; at day 30 the shop owed ₹120 again.

**Fix (0045):** the reserve also counts fee-funded goods ordered and not yet dispatched (the sub-order's brand cost),
and pieces dispatched but not yet received.

**Param:** decision 0028 lists goods "on the shelf, sold, or in a return box". CLAUDE.md says the fee is reserved
"until their 30 days pass". 0045 reads that as also covering goods ordered and on the way. Please confirm.

#### G3 — must fix. "Mark paid" can refuse a payout whose bank transfer has already been made
`0044_start_payout.sql:61-64` (and `:57-59`).

**What is wrong**
- Once a payout is started, staff make the bank transfer. But "Mark paid" still refuses if the balance has dropped below the payout.
- Refills can no longer cause that, but other charges can: a day-30 fee shortfall (new in 0038), reverse freight on a
  return box, a QAPDA pickup of a customer return, or an online sale whose shop share is negative.
- The same refusal happens if the approval threshold is lowered between Start and Mark paid, or if the approver types in the UTR.
- When it is refused, the money has left the bank, the books show no payout, and the statement is stuck at "processing".

**Reproduced**
1. QAPDA owes a shop ₹1,000, and staff start a ₹1,000 payout.
2. The 00:35 day-30 close charges the shop a ₹120 fee shortfall.
3. "Mark paid" is refused ("The balance is now below this payout").
4. Result: ₹1,000 is gone from the bank, and escrow in the books is overstated by ₹1,000.

**Fix (0045)**
- A started payout is always recorded.
- If the balance goes below zero, the next weekly run issues a due for the gap, as for any other debt.
- The audit records the balance before and the amount overdrawn.
- Approval stays enforced at Start, before the money moves.

### Notes (no change needed to merge)
1. **A replacement of a refill piece returned on exit is not covered by decision 0028. Ask Param.**
   - Example: an MRP ₹1,000 refill piece (brand ₹400, refill price ₹600) is sent back for Replace, and the replacement is later returned on exit.
   - Today the shop gets ₹500 (half the MRP) from the fee. The ₹400 left-over refill money stays in stock clearing for good, and QAPDA keeps its ₹200.
   - Any left-over refill money of a shop that exits is likewise never paid out.
2. **The reserve can be too high.**
   - Replacement pieces are reserved at their full brand rate, although left-over refill money pays first.
   - An exit refund can therefore be capped too low. The extra stays in the fee after day 30, and nothing refunds it.
   - The exit's final settlement needs a manual check.
3. **Pieces missing from a return box stay reserved** until the discrepancy is decided.
   - A "void" or "returned to brand" decision releases them with no day-30 brand payment and no refund (earlier note 6).
4. **One QAPDA admin can turn the second approval off alone** (0039).
   - The threshold can be raised to ₹100 crore (it is audited), and that admin can then pay out without a second person.
   - Consider a cap, or a second admin for the change. **Param to confirm ₹50,000.**
5. **Orders placed before 0039 have no locked rates.** They settle at the rates of the day they settle (a fallback). Backfill them, or accept this.
6. **Some new functions can be run by PUBLIC:** `start_payout`, `approve_payout`, `set_approval_threshold`, `approval_threshold` and `my_fee`.
   - `anon` cannot reach the `settle` schema, and each function checks for staff, admin or the owner. Tidy this up later.
7. **"Cancel statement" on a started payout** removes it from the books, even if the transfer did happen.
   - The audit keeps `was: processing`.
   - Make Admin ask "the transfer did not happen?" before cancelling, or require a second person.
8. **`run_day30` holds each shop's lock until the whole run commits.**
   - Refills and payouts of those shops wait for the run.
   - That is seconds at today's scale.
9. `specs/ledger/SPEC.md` did not describe 0038 or 0044. This is added on this branch.

### What is on branch `review/money-pr2-0044`
- `supabase/migrations/0045_fee_reserve_refill_money_payout_record.sql`: G1, G2, G3. This is money code and needs its own fresh review.
- `db/tests/checks_0045.sql`: fails on the PR head (G1) and passes with 0045. G2 and G3 were also reproduced by hand on the PR head.
- `specs/ledger/SPEC.md`, `specs/ledger/CHANGELOG.md`, and this report.
- No PR was opened, and nothing was pushed to `claude/keen-tesla-679xam`.

Still open for Param: confirm G2's reading of the reserve, note 1 (the replacement of a refill piece on exit), the
₹50,000 threshold (note 4). (Decisions 0027 and 0028 were confirmed by Param in the build session.)

## Review of 0045 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0045_fee_reserve_refill_money_payout_record.sql`, `db/tests/checks_0045.sql` or
`0046_settle_grants.sql`. Reviewed at PR head `151ced2`. Decisions 0027 and 0028 were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass, on the PR head and with 0047 below).
- A throwaway local Postgres: one copy with every migration up to 0044 and every existing check as fixtures, and one
  with 0045 and 0046 added. Nothing was run against qapda-qa.
- The 0045 backfill was run on data made under 0038's rules. The fee reserve was traced through each step of an order.
  One race was run with two `psql` sessions.

### Verdict

| Migration | Verdict |
|---|---|
| 0045 G1 left-over refill money | **OK.** It is counted exactly and the backfill is correct |
| 0045 G2 fee reserve covers goods ordered or on the way | **OK after fixes.** Nothing is reserved twice and cancelling releases the reserve. H1 must be fixed: replacement goods are reserved twice over, once by the fee and once by the refill money |
| 0045 G3 a started payout is always recorded | **OK** |
| 0046 grants | **OK to merge** |

**Overall: OK after fixes.** The fix is migration **0047** on branch `review/money-pr2-0045`
(`db/tests/checks_0047.sql` fails on the PR head and passes with 0047). 0047 is money code and needs its own fresh review.

### What is right (checked, no change needed)

| Check | Result |
|---|---|
| G1: exact left-over | Left-over = brand cost of refill pieces accepted in **Replace** returns (`refill_left_paise`, set at inspection under the return-row and shop locks) − day-30 uses, capped by stock clearing. Exit returns, refill pieces not yet delivered, and missing pieces never count. The `checks_0045` G1 case: the replacement piece is paid from the fee, and stock clearing ends at ₹0, not −₹120. |
| G1: backfill | On data made under 0038: one Replace return holding a refill piece (₹120) and a first-stock piece. The brand later re-packed the refill piece for another shop's order. A replacement piece then closed at day 30 from stock clearing. After 0045: `refill_left_paise` = ₹120 (the refill piece only, costed by its pack *before* the inspection, so the later re-pack is ignored). One use of ₹120 was recorded, and the free left-over is ₹0. Correct. |
| G2: no double reservation | Shop with an upgrade order of 2 pieces (₹120 each) and the reserve at each step. Placed: ₹240. Packing, one box sealed: ₹240. Dispatched: ₹240. One box received: ₹240. Last box received, with one piece reported missing: ₹120 (see note N1). Missing piece decided "with the shop": ₹240. Replace order of 3 placed: ₹600. Cancelled: ₹240. Refill order placed: ₹240 (refills are not the fee's). First order cancelled while packing: ₹240. A received piece keeps its box serial, but its status is `received`, so `unreceived_in_boxes` skips it. Each transition is one transaction, and the reserve is read in one snapshot (all helpers are `stable`), so no reader sees a half-moved order. |
| G2: who waits | Only `refill` orders use `awaiting_payment`, so no unpaid order can hold the fee reserved forever. A Replace order can only be placed after inspection, by which time the slow pieces have already left the reserve. |
| G3 | `mark_paid` always posts `payout:<statement>` (debit payable, credit escrow cash) and audits the balance before and the amount overdrawn. Only `franchisee_payable` can be charged between Start and Mark paid. Brand and rider payables are debited only by payouts. So the overdraw becomes a due at `run_week`'s `balance < 0` branch. Approval is enforced at Start (0044), before the money moves. |
| Entries balance; accounts, signs | No new kind of entry. The day-30 lines are unchanged from 0038: credit `brand_payable` = stock clearing + fee + shop. `inspect_return`'s postings are unchanged. |
| Idempotency | No new keys. One `refill_money_uses` row per (run, shop, brand) replace group, written in the same transaction as its `day30:<run>:…:replace` entry. Every run has a fresh run id. |
| Grants / isolation | 0045's helpers are closed to PUBLIC. `refill_money_uses` has RLS (staff select only), and apps can only select from `orders.returns`, so a shop cannot set `refill_left_paise`. 0046 closes `start_payout`, `approve_payout`, `set_approval_threshold`, `approval_threshold` and `my_fee` to PUBLIC and grants them to `authenticated`. |
| Lock order | 0045 adds no lock. The paths are unchanged: statement row → `shop-balance` (`mark_paid`, `start_payout`, `recover_due`); return row → `shop-balance` (`inspect_return`); day-30 lock → `shop-balance` per shop in shop order. No path holds a `shop-balance` lock and then waits on a statement row, and the week and wallet locks are never combined with these. No cycle. |
| Race (two `psql` sessions) | Session A inspected a Replace return of a refill piece (₹120) and held the shop lock for 3 s. Session B started the day-30 close with a replacement piece due. B waited for A's commit, then paid the replacement from the new ₹120 left-over, with the fee untouched and stock clearing at ₹0. |
| Decisions 0027 / 0028 | No gateway-fee lines and no referral share. Refund rules unchanged: half MRP from the free fee; the refill price for refill pieces on exit. |

### Findings

#### H1 — should fix (fixed in 0047). Replacement goods are reserved from the fee although the refill money pays for them; an exit refund is cut
`0045_fee_reserve_refill_money_payout_record.sql:79-84` (`settle.fee_reserved`), with `:70-76`.

**What is wrong**
- At day 30, replacement pieces are paid first from left-over refill money and only the rest from the fee (0038, 0045).
- But the reserve counts them at their full brand cost against the fee. This is true when they are held (since 0038)
  and, since 0045, also when they are ordered or on the way.
- So the fee is over-reserved by up to the left-over refill money.
- An exit refund is cut. Because it is worked out once, at inspection, the cut part stays in the fee after day 30, and nothing refunds it.
- A due recovery takes less than the free fee.
- QAPDA does not lose money. The shop does.

**Example** (reproduced at these amounts)
1. A shop's fee holds ₹240. It has two first-stock pieces (brand ₹120 each, MRP ₹300).
2. It sent a refill piece (brand ₹120) back for Replace, and placed a ₹120 replacement order. The ₹120 left-over refill money will pay for that order.
3. On exit it returns one first-stock piece. The refund should be ₹120: half the MRP is ₹150, capped by the free fee of ₹240 − ₹120 still needed.
4. Today the refund is **₹0**, because the reserve is ₹120 + ₹120 for the replacement.
5. Later the replacement is paid from the refill money and the other piece from the fee. The fee still holds **₹120 that is never refunded**.

**Fix (0047)**
- The replacement part of the reserve = its brand cost − the left-over refill money (never below ₹0). This is exactly what day 30 will take from the fee for it.
- Other kinds are unchanged.
- With 0047: refund ₹120, fee ₹0 after day 30, brands fully paid, stock clearing ₹0.

### Notes (no change needed to merge)
- **N1. A piece reported missing from a delivered box leaves the reserve until QAPDA decides.**
  - When the last box of an order is received, the order becomes `received`, and a piece reported missing is no longer counted.
  - If QAPDA then decides "with the shop", the piece is reserved again with a fresh 30 days.
  - In between, a due recovery could take its fee. At day 30 the shortfall would come back as a due.
  - Pieces missing from a *return* box stay reserved (note 3 above). Small; track.
- **N2. The backfill does not repair what the old G1 bug already did.**
  - If, before 0045, a replacement piece was paid from the money of refill pieces not yet delivered, stock clearing is
    still short by that amount. When those refill pieces reach day 30 it goes negative.
  - Later genuine left-over refill money offsets it, because the past use is counted against it.
  - Before real money flows, run a read-only check on qapda-qa (stock clearing below the brand cost of open refill pieces) and correct any case with a reversing entry.
- **N3. Nit: two rules for "refill piece".** `inspect_return` counts a refill piece only if it has a refill price; the
  backfill does not check this. Every refill line carries a refill price, so there is no effect.
- **N4. Nit: no link from a use row to its entry.** `refill_money_uses` rows are linked to their run and shop, not to
  the journal entry. They can be matched through `day30:<run>:…:<shop>:replace`.
- **N5. `orders.fee_goods_not_received` (0045) is no longer called after 0047.** It is left in place: migrations are additive, and it is harmless.
- **N6. Param: please confirm G2's reading.** It is still open: the fee is reserved for fee-funded goods ordered and on the way, not only those on the shelf, sold or in a return box.

### What is on branch `review/money-pr2-0045`
- `supabase/migrations/0047_fee_reserve_replace_covered.sql`: fixes H1. This is money code and needs its own fresh review.
- `db/tests/checks_0047.sql`: fails on the PR head and passes with 0047.
- `specs/ledger/SPEC.md`, `specs/ledger/CHANGELOG.md`, and this report.
- No PR was opened, nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0047 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0047_fee_reserve_replace_covered.sql` or `db/tests/checks_0047.sql` (first block).
Reviewed at PR head `ff3264e`. Decisions 0027 and 0028 and the questions open for Param were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm typecheck`, `pnpm db:test` (all checks pass, on the PR head and with the added check below).
- A throwaway local Postgres: one copy with every migration up to 0046 and every check as fixtures, and one with 0047 added.
  The 0047 check fails without 0047 (reserve ₹360, should be ₹240) and passes with it. Nothing was run against qapda-qa.
- Under-reserve was tested by taking **everything the fee shows as free** (as a due recovery or an exit refund would)
  before each day-30 close, then checking that the fee and the refill money still paid every brand cost. Sequences:
  (A) left-over ₹120 below a ₹240 replacement, one piece held and one on the way, two day-30 closes on different days;
  (B) left-over ₹240 from two Replace returns, a ₹120 replacement closed first, a second replacement placed afterwards;
  (C) a replacement piece itself sent back for Replace, then a new replacement order.

### Verdict: **OK to merge.** H1 is closed, and no sequence found under-reserves. No change to the migration is needed.

### What is right (checked, no change needed)

| Check | Result |
|---|---|
| H1 closed | The replacement part of the reserve is now max(brand cost of replacement goods − free left-over refill money, ₹0). It counts goods held (including in a return box), on the way, and ordered (`fee_goods_not_received_by_kind` returns the same two parts as 0045's `fee_goods_not_received`, split by order kind). The H1 example now refunds ₹120 on exit, the fee ends at ₹0 after day 30, brands are fully paid and stock clearing ends at ₹0. |
| Cannot under-reserve | Day 30 pays replacement groups from `least(group, free left-over)` and the rest from the fee. Summed over any order of closes, the fee pays exactly max(replacement − left-over, 0), the amount now reserved. Each close lowers the reserve by exactly what it takes from the fee. The free left-over goes down only through replacement closes (`refill_money_uses`). Every other debit of stock clearing (refill day-30, refill returned on exit, refill cancelled) uses that refill's own money, not the left-over. Sequence A: ₹120 taken out at the start; both closes paid in full; nothing charged to the shop; stock clearing ₹0. Sequence C: ₹0 free throughout; fee and stock clearing both end at ₹0. |
| Left-over only offsets replacement goods | It is subtracted only from the replacement part, never from first-stock or upgrade goods. When no replacement is open, it changes nothing. |
| Old G1 damage (note N2 of 0045) | The 0045 backfill counts a past wrong use as a use, so the free left-over is cut by it. 0047 then subtracts only the genuine remainder, which matches what day 30 will take. |
| Entries, keys | 0047 posts no entry and adds no idempotency key. `run_day30` and `inspect_return` are unchanged. |
| Grants | `fee_goods_not_received_by_kind` is closed to PUBLIC, `anon` and `authenticated` (checked with `has_function_privilege`), and granted to `service_role` only. Re-creating `fee_reserved` keeps 0038's revoke. `my_fee` still works, because it is security definer. |
| Locks | No lock is added. `fee_reserved` stays a `stable` read. It is read under the `shop-balance` lock that exit inspection, due recovery and day 30 already take. Replace inspection, the only thing that adds left-over money, takes the same lock. No new cycle. |

### Findings
None that block merge.

#### J1 — nit (added on this branch). The 0047 check covered only a replacement fully paid by left-over money
- `db/tests/checks_0047.sql` showed that the reserve drops. It did not show that the lower reserve is still enough.
- Added sequence A as a second block, rolled back so its future-dated day-30 runs do not touch other checks' pieces.
  It fails without 0047 and passes with it.

### Notes (no change needed to merge)
- **K1. A replacement that costs the brand more than the fee and left-over hold becomes a due at day 30. This is not caused by 0047.**
  - Sequence B placed ₹240 of replacements against ₹120 of left-over, with the fee fully reserved for first stock.
  - The reserve showed ₹360 against a ₹240 fee, so ₹0 was free. Nothing could be taken out, and day 30 charged the shop ₹120 as a due.
  - This is the 0038 backstop working. Replace credit is counted at MRP, so it is reachable only when the replacement's
    brand rate is above the rate of the pieces sent back. Same as before 0047.
- The questions still open for Param (G2's reading of the reserve; a replacement of a refill piece returned on exit,
  including left-over refill money stranded when a shop exits; the ₹50,000 approval threshold) are unchanged by 0047.

### What is on branch `review/money-pr2-0047`
- `db/tests/checks_0047.sql`: the added check (J1). `specs/ledger/CHANGELOG.md`, and this report.
- No new migration: 0047 needs no fix. No PR was opened, nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.


---

## Second review of 0037 (branch review/money-0037-fixes; its fix is migration 0048 on the PR branch) (27 Nov 2026, fresh session — CLAUDE.md rule 8)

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


---

### Param's answers (27 Nov 2026), recorded in decision 0034
- **G2 confirmed:** the fee is held back until the return period ends, including goods ordered or on the way.
- **Note 1 of the review of 0038–0044 (replacement of a refill piece on exit):** the shop gets back only the fee. The
  replacement is refunded at half its MRP from the free fee, and the refill money left over stays with QAPDA. Unused
  replace credit is not refunded either. This is what 0045 and 0047 already do, so no change is needed.
- **The ₹50,000 cap (note 4):** keep the second approval, with no cap on the threshold. No change: PRD 20.5 and decision 0029 stand.

## Second review of 0047 (27 Nov 2026, another fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0047_fee_reserve_replace_covered.sql`, `db/tests/checks_0047.sql` or the 0047 lines in
`specs/ledger/`. Reviewed on branch `review/money-pr2-0045` (based on PR head `151ced2`). Decisions 0027, 0028, 0029
and 0034 were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass, with the new `checks_0047_review.sql`).
- `checks_0047.sql` fails without 0047 (reserve ₹360 instead of ₹240) and passes with it.
- A throwaway local Postgres with every migration and every existing check as fixtures. Each scenario below ran in a
  rolled-back transaction. One race was run with two `psql` sessions. Nothing was run against qapda-qa.

### Verdict: **OK to merge.** No must-fix finding. 0047 needs no change.

### Why 0047 matches day 30 exactly
- Day 30 (0045 `run_day30`) pays a shop's replacement groups from one shared pot: the left-over refill money
  (`refill_money_free`). It does this after that shop's refill groups, and across all brands. Over one run or many,
  the fee pays sum(replacement brand cost) − left-over, never below ₹0. Anything the fee cannot cover becomes a due.
- 0047 reserves exactly that: max(replacement brand cost − `refill_money_free`, 0). Every other kind is reserved in full, as in 0045.
- Left-over money cannot shrink while replacement goods wait. Stock clearing always equals the brand cost of refill
  goods held or on the way, plus (left-over − uses). Refill closes, exit refill returns and refill cancellations only
  take out their own goods' money. A use is recorded only when a replacement closes, and the reserve falls by the
  same amount. So `min(left − uses, stock clearing)` is always `left − uses`. Checked on every fixture shop: the only
  gap came from old test entries with made-up keys (`day30:B`), not from any real flow.

| Scenario (₹, CLN brand ₹120, BB brand ₹140) | Reserve before | Day 30 took from fee | Left behind |
|---|---|---|---|
| Two brands' replacements + one first-stock piece, one run, ₹120 left over, fee ₹260 | ₹260 | ₹260 | fee ₹0, stock clearing ₹0, no due |
| Replacements held, on the way and ordered; two runs; ordered one cancelled | ₹260 → ₹240 → ₹120 | ₹20, then ₹120 | ₹120 free fee (the cancelled order) |
| Paid refill not yet delivered, cancelled between the check and day 30 | ₹120 | ₹120 | ₹0. The refill is refunded to the balance (₹180) |
| Old data (N2): before 0045 a replacement spent ₹120 refill money that was not left over; later a real ₹120 left-over | ₹120 (in full: left-over net of the old use is ₹0) | ₹120 | ₹0, stock clearing ₹0 |
| Left-over ₹120 never spent; first-stock piece held | ₹120 (not ₹0) | — | Unused left-over frees no other fee (0034 §3) |

| Check | Result |
|---|---|
| Ordered → dispatched → received → cancelled | Each replacement is counted once, in one state, by the kind of its order or origin box. These are the same kinds `run_day30` groups by. Cancelling releases it. |
| Exit refund (`inspect_return`) | Uses `fee_free`, so it is no longer cut by replacements the refill money pays (`checks_0047`: ₹120, not ₹0). A replacement piece returned on exit gets half its MRP from the free fee. The left-over stays with QAPDA (0034 §2). |
| Due recovery (`recover_due`), `my_fee` | They take or show the same free fee, so they now take or show slightly more, and correctly. |
| Grants | `fee_goods_not_received_by_kind` is closed to PUBLIC and `authenticated`. `fee_reserved`, `fee_free` and `refill_money_free` are still closed (CREATE OR REPLACE keeps their grants). `my_fee` is for `authenticated` only. All helpers are `stable`, `security definer`, with an empty `search_path`. |
| Snapshot / locks | 0047 adds no lock. The reserve is read inside one statement, so every stable helper sees one snapshot. Race: session A ran `run_day30` (a replacement used the ₹120 left-over) and held it open for 4 s. Session B's exit inspection waited for A's commit on `shop-balance`, then refunded ₹120 from a fresh snapshot. Final state: fee ₹240, reserve ₹240, stock clearing ₹0. |
| Decisions | 0047 posts no entry, so there are no gateway lines (0027) and no referral share (0028). Refund rules are as 0034: on exit, a replacement piece and unused replace credit give back only fee. 0047 does not touch payouts: the second approval stays, with no cap (0029, 0034 §4). |

### Findings

#### K1 — should fix, pre-existing (not caused by 0047; Param to decide the rule). Fee freed by unspent Replace credit can be taken by a due recovery, then comes back as a due
`0038_fee_reserve_refill_returns.sql:111` (`recover_due` takes `fee_free`), `0026_upgrade.sql:143-158` (`place_replace`
does not check the fee).

**What is wrong**
- When fee-funded slow pieces are accepted back for Replace, they leave the reserve at once, but the replacement is ordered later.
- In between, their brand cost shows as free fee. A due recovery can take it.
- When the replacement is ordered and reaches day 30, the fee is short. The shortfall becomes a new due with nothing behind it (the S1/G2 problem again).
- An exit refund cannot cause this: it is half the MRP, and brand cost is at most half the MRP.

**Example (reproduced)**
1. Fee ₹300. Two first-stock pieces (brand ₹120 each, MRP ₹300).
2. Piece A is accepted back for Replace. The reserve is ₹120 and the free fee ₹180.
3. A ₹180 overdue due is recovered from the fee. The fee is now ₹120.
4. A ₹300 MRP replacement (brand ₹120) is ordered. At day 30 the fee pays ₹120 of the ₹240 brand cost.
5. **₹120 becomes a new due on the shop.**

**Fix (needs Param's rule, CLAUDE.md rule 9; not done here)**
- Keep the fee reserved for unspent Replace credit from fee-funded pieces (their brand cost) until a replacement is ordered.
- Release it when the shop exits (decision 0034 §3 already says unused credit is not refunded).
- Alternatively, let `place_replace` refuse an order the free fee cannot cover.

#### K2 — nit, no change. The stock-clearing cap in `refill_money_free` does not catch a hand-made shortfall
`0045:45-50`. Stock clearing also holds the money of refill goods held or on the way. So if stock clearing were ever
short of `left − uses`, the cap would not lower the left-over, and the reserve could be too low. Code cannot cause
this (see the equation above). The pre-0045 bug (N2) is counted through the backfilled uses, so the reserve is full,
not low (scenario 4).
- If N2's clean-up on qapda-qa corrects stock clearing by hand, post the reversing entry together with a matching
  `refill_money_uses` row, so the equation still holds.
- Optional hardening: cap by stock clearing − the brand cost of refill goods held or on the way.

#### K3 — nit, no change. Orders are placed without the `shop-balance` lock
`place_replace`, `place_order` and `place_upgrade` do not take the shop lock. An order placed at the same instant as
an exit inspection or a due recovery is not seen by that read. Day 30's backstop turns any gap into a due. The
amounts are those of K1. This is pre-existing, and 0047 makes it smaller.

### What is on branch `review/money-pr2-0047` (from `review/money-pr2-0045`)
- `db/tests/checks_0047_review.sql`: scenarios 1, 4 and 5 above as automated checks (no migration).
- `specs/ledger/SPEC.md` (the reserve never goes below zero; unused left-over frees no other fee), `CHANGELOG.md`,
  `tests/plain-english.md` (line 16), and this report.
- No migration was needed, so there is no 0048. No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam` or `review/money-pr2-0045`.

Open for Param: K1 (should the fee stay reserved for Replace credit not yet spent?).

## Review of 0048 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0048_due_capped_at_debt.sql`, `db/tests/checks_0048.sql`, or the 0038 it was ported from.
Reviewed at PR head `9902654`, against `pay_due` / `recover_due` in 0037 and `recover_due` / `fee_free` in 0038, `due_paid`
and `refill_blocked` (0022), `payments.capture` (0035/0036) and `run_week` (0043/0044). Decisions 0027, 0028 and 0034
were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass).
- `checks_0048.sql` **fails** with the 0037 `pay_due` and the 0038 `recover_due` put back ("The shop's balance has
  changed…"), and passes with 0048.
- Extra scenarios in rolled-back transactions on a throwaway local Postgres (all migrations + every check as fixtures),
  plus one two-session race. Nothing was run against qapda-qa.

### Verdict: **OK to merge.** No must-fix finding. 0048 needs no change. L1 (spec text) is fixed on this branch; L2–L4 are nits.

### What is right (checked, no change needed)

| Check | Result |
|---|---|
| The amount charged matches what is posted | `pay_due` starts the payment for `owed`. `capture` passes `p.amount_paise` to `due_paid`, which posts exactly that, and the gateway fee (0036) is booked on the same amount. On a ₹30 due where ₹20 is owed: payment ₹20, `due:` entry ₹20, balance ₹0, status `collected` (checks_0048 §3). |
| A payment started before the debt shrank | ₹30 due, the shop starts paying ₹30, then a ₹25 sale arrives, then the capture. Posted ₹30 (what the gateway took), balance **+₹25**, status `collected`. The next run makes a **₹25 payout** and no due. Nothing is lost; the money comes back within a week. |
| Recovery never takes reserved fee | `take = least(owed, fee_free)`. Fee held ₹16,755, reserved ₹10,540, free ₹6,215. A due of ₹6,265 with ₹10 of sales since (owed ₹6,255): took **₹6,215**. Fee held after = ₹10,540 = the reserve. Status `part_recovered`, balance −₹40, Refill still blocked. The next run makes a **₹40** due. |
| Recovery never takes more than the current debt | ₹3,000 due, ₹100 sale: took ₹2,900, balance ₹0 (checks_0048 §1). Two dues of ₹30 and ₹20 with ₹25 owed: ₹25, then the second is refused (§2). |
| The same two dues recovered at the same moment | Session A recovered the ₹30 due and held it for 3 s. Session B's recovery of the ₹20 due **waited about 2 s** on the `shop-balance` lock, then read the new balance and was refused ("owes nothing now"). Final: balance ₹0, `recovered:2500`, the ₹20 due still open for staff to cancel. |
| Statuses | `recovered` when all that is still owed came from the fee (`take = owed`). `part_recovered` when the fee fell short, including when it took ₹0. `collected` comes from `due_paid`, unchanged. `owed = 0` is refused before any status is set, so `recovered` with ₹0 cannot happen. |
| Checks from 0037 kept | Statement row locked `for update`, then the `shop-balance` lock (same key as `place_refill`), then the balance is read. Each plpgsql statement takes a new snapshot, so it sees what the lock holder committed. Refused when nothing is owed. Only the owner can pay (staff: "Due not found"). Only staff can recover. Not before `due_by`. A second recovery is refused ("already recovered"). |
| `run_week` (0043/0044) | Unchanged. It counts only `open` / `processing` dues as cover, so a `recovered` or `part_recovered` due is never counted twice. A `part_recovered` due leads to a new due for exactly the rest (₹40 above). |
| `refill_blocked` | Clears after a full recovery of a shrunk due (checks_0048 §1). Stays blocked after a part recovery while the balance is negative. |
| Idempotency keys | Unchanged: `recover:<statement>` and `due:<statement>`. Posting happens only while the status is `open` (or, for `due_paid`, once for each statement). |
| Grants | `pay_due` and `recover_due`: `authenticated` and `service_role` only, as before (`pg_proc.proacl`). `due_paid` and `fee_free` stay closed. Both are `security definer` with an empty `search_path`. |
| Locks | 0048 adds no lock and changes no order. Statement row first, then `shop-balance` (`recover_due`, `mark_paid`). The functions that take only `shop-balance` (`place_refill`, `run_day30`, `inspect_return`) never lock statement rows. No new cycle. |
| Every entry balances | 0048 adds no posting kind. Its lines are the same two lines as in 0022, 0034 and 0038. |

### Findings

#### L1 — should fix, docs only (fixed on this branch). The ledger spec still describes 0037's rule
`specs/ledger/SPEC.md:49-50` still said that "a due the current balance no longer shows cannot be paid or recovered".
That is the rule 0048 replaces. The Store OS changelog and the plain-English tests had no line for 0048. This is
CLAUDE.md rule 2.
- Fixed here: SPEC.md now says a due is paid or recovered for the smaller of the statement and the current debt (from the
  free fee only), and only a due with nothing owed is refused. `specs/store-os/CHANGELOG.md` has the line.
  `specs/ledger/tests/plain-english.md` step 13 has the ₹3,000 / ₹2,900 example.

#### L2 — nit, no change. Each open due is capped at the whole debt, not at the debt less what other dues are already collecting
`0048_due_capped_at_debt.sql:20` and `:38`. `owed` reads only the posted balance. A UPI payment started on another due of the same shop is not
counted until it is captured.
- Example (reproduced): dues of ₹30 and ₹20, and the shop now owes ₹25. It presses Pay on both. It is charged **₹25 and ₹20 = ₹45**. Both captures land, and the balance is **+₹20**.
- The same happens if staff recover the ₹20 due while the shop's ₹25 payment is still open. The fee gives ₹20 too many.
- Nothing is lost. The next weekly run pays the ₹20 back. QAPDA bears the gateway fee on the extra ₹20 (about ₹0.40 at
  2%). Two open dues for one shop are rare: a new due is made only for debt that no open due covers.
- If wanted later: subtract the shop's other open (`created`) due payments from `owed`. This is the same family as note 1
  of the second review of 0037. It is not needed to merge.

#### L3 — nit, no change. The screens show the statement amount, not what was charged or recovered
`apps/store-os/app/money.tsx:76-78` and `apps/admin/app/settlements/page.tsx:53`. With 0048 a recovered or collected
due can be for less than its statement more often.
- The shop sees "Pay ₹3,000 by UPI", then a payment card for ₹2,900.
- Admin shows "Owes QAPDA ₹3,000 · Recovered from the fee" when ₹2,900 was taken.
- The books are right, and `recovered_paise` holds the real amount. Show `recovered_paise`, and the charged amount, next
  to the status.

#### L4 — nit, pre-existing (0022/0037). Two small loose ends around a payment already open
- When `pay_due` refuses because nothing is owed, an earlier open payment on that due is not cancelled. If it is still
  captured, the shop overpays, and the next run pays it back.
- `pay_due` locks the statement, then the old payment. `capture` locks the payment, then the statement. If the shop
  presses Pay again just as the gateway confirms the earlier payment, Postgres cancels one of the two with a deadlock
  error. No money moves wrongly; the shop presses Pay again.

### For Param (rule 9): nothing new to decide
0048 follows PRD 20.4 (a due is what the balance owes) and keeps the fee reserve (decisions 0028 and 0034).

### What is on branch `review/money-pr2-0048` (from PR head `9902654`)
- `specs/ledger/SPEC.md`, `specs/ledger/tests/plain-english.md`, `specs/store-os/CHANGELOG.md` (L1), and this report.
- No migration was needed, so 0050 is not used. No PR was opened. Nothing was approved or merged, and nothing was
  pushed to `claude/keen-tesla-679xam`.

---

## Review of 0050 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0050_sponsored_placements.sql` or `db/tests/checks_0050.sql`. Reviewed at PR head
`1bd0fe5`, against `engage.spend` and the wallet lock (0035), `engage.rates` / `set_rates` (0029) and
`ledger.post_entry`. Decisions 0024 and 0036 were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass), `pnpm typecheck` (clean). Before and after the fix.
- Two-session races on a throwaway local Postgres (all migrations + every check as fixtures). Session A ran inside a
  transaction held open for 2 s while session B ran. Nothing was run against qapda-qa.
- `checks_0052.sql` **fails** on 0050 alone ("FAIL: two running placements for one product") and passes with 0052.

### Verdict: **OK after fixes.** B1 and B2 must be fixed before merge. The fix is migration 0052 on branch `review/money-pr2-0050`. S1, S2 and L1 are fixed there too.

### What is right (checked, no change needed)

| Check | Result |
|---|---|
| Each day charged at most once | Key `ad:<campaign>:<date>`, plus the `ad_days` primary key. `charge_ad_day` locks the campaign row and then re-checks `ad_days` (a new snapshot, so it sees what the lock holder committed). Job twice on one day: 0 and 0. Two jobs **at the same moment** for one date: the second waited on the row lock, then found the day and charged nothing. Its return count said 1 (cosmetic, note N2). |
| start_ad and the 00:20 job on the same day | A start held open across the job: the job never saw the uncommitted campaign. The job run again later skipped the day `start_ad` had charged. One day, ₹200. |
| Short wallet | `spend` raises before it posts. The subtransaction rolls back, the campaign is paused, and nothing is posted. At start: wallet ₹1.00 → refused, wallet still ₹1.00, **0** new ledger entries, **0** new campaigns. (`checks_0050` §4 covers the job.) |
| Stop | Status `stopped`. The job only bills `active`, so later days are not charged. Today's charge stays (decision 0036 §3). No refund entry is needed. |
| Rate locked at start | `day_rate_paise` is stored on the campaign. `charge_ad_day` uses it, not the card. |
| `rates()` merge | Defaults `||` the stored card. An old stored card (no `ad_day`, description ₹9) → `ad_day` 20000, description 900. No stored card → the defaults. The AI and WhatsApp keys are unchanged. `set_rates` accepts `ad_day` (0–9,999,999 paise). |
| Entries balance | 20 `wallet_usage` entries with `ad:` keys, net 0. Debit wallet = credit `qapda_ads`, through the reviewed `spend`. Ledger paise = `ad_days` paise. |
| Grants (`pg_proc.proacl`) | `anon`: only `sponsored` and `count_views`. `start_ad`, `stop_ad` and `bill_ads`: `authenticated` (each checks the role inside). `charge_ad_day` and `today`: closed. No default ACLs on `engage`. Tables: `select` only, through RLS. |
| `count_views` can't charge | It only adds 1 to `impressions` for up to 20 active ids. Nothing reads `impressions` for money. Abuse can only inflate the brand's view counter (decision 0036 §1 already accepts this). See S2 for its locks. |
| Lock order | Campaign row → wallet advisory lock (`spend`). No function takes the wallet lock and then a campaign row. `stop_ad` takes the row only. AI and WhatsApp spends take the wallet only. No cycle. |

### Findings

#### B1 — must fix (fixed in 0052). Two starts for one product at the same moment make two paid placements
`0050_sponsored_placements.sql:87-88`. The check "already has a running placement" and the insert are not protected. The
second session cannot see the first one's uncommitted row.
- **Reproduced:** the brand owner presses Start twice (double click, or two tabs) on one product, 5 days. Result: **two
  active campaigns**, ₹400 taken on day 1, and ₹400 on every later day. That is **₹2,000 for a ₹1,000 placement**.
- **Fix (0052):** `start_ad` takes a per-product advisory lock before the check. A partial unique index
  `ad_campaigns_one_running (product_id) where status = 'active'` backs it up. After the fix, the same race gives one
  campaign and ₹200. The second click gets "This product already has a running placement".

#### B2 — must fix (fixed in 0052). `charge_ad_day` does not re-check status or days left after it takes the lock
`0050:66-74`. `bill_ads` picks the campaigns and counts their days when its loop starts (`0050:114-118`). `charge_ad_day`
then locks the row but trusts what the loop saw.
- **Stop during the job (reproduced):** the brand stops a placement just as the 00:20 job reaches it. The job waits for
  the stop, then charges anyway. Status `stopped`, **₹200 taken for a day that is never shown** (`sponsored()` hides
  stopped campaigns). This breaks decision 0036 §3.
- **Two runs for different dates (reproduced):** a 2-day placement with 1 day charged. The job (day 2) and a staff run
  (day 3) happen together. Both see "1 of 2" and both charge. Result: **3 days charged for 2 bought, ₹200 extra**.
- **Fix (0052):** under the row lock, `charge_ad_day` returns false (no charge, no pause) if the status is not `active`,
  or if the days charged are already ≥ the days bought. After the fix: stop during the job → ₹0. The two runs → exactly 2 days.

#### S1 — should fix (fixed in 0052). `bill_ads(<date>)` charges any date: before the start, or in the future
`0050:109`, `:118`. Staff (or a script) can pass any date.
- **Reproduced:** `bill_ads(today − 10)` on a placement started today charged **₹200 for 18 Nov**, a day before the
  placement existed. That day also uses up one of the days bought.
- A future date charges early. If the brand then stops before that day comes, it has paid for a day that never started
  (against 0036 §3).
- **Fix (0052):** only a date from the start day (IST) up to `engage.today()` is charged. `checks_0050` now moves its
  campaign's start back two days instead of billing future dates.

#### S2 — should fix (fixed in 0052). Public view counting waits behind the billing job and can deadlock with it
`0050:134-138`. `count_views` (anon, called from every customer page) updates `ad_campaigns` rows. `bill_ads` holds
every charged campaign row locked until the whole run commits.
- **Reproduced:** with a campaign row locked, an anonymous `count_views` call **waited 2.5 s**. During the nightly run,
  every page view of a sponsored product waits too.
- `count_views` locks rows in index order. The job locks them in its loop order. These can form a cycle. Postgres then
  cancels one side. If it cancels the job, **the whole night's billing rolls back for every brand**: no day is charged,
  so no ad is shown that day. No money is wrong, but QAPDA loses a day of revenue and brands lose a day.
- **Fix (0052):** `count_views` uses `for update skip locked`. A busy campaign's view is simply not counted, and the
  public never waits. `bill_ads` loops `order by id`, so two runs wait for each other in the same order. After the fix,
  the same call returned in 0.03 s.

#### L1 — fix (fixed in 0052). Staff cannot run `bill_ads()` without a date
The default `engage.today()` runs with the caller's rights, and `today()` is closed to `authenticated`. Staff calling
`bill_ads()` got "permission denied for function today". The cron job runs as `postgres`, so it was not affected.
- **Fix:** `grant execute on engage.today() to authenticated`. It returns only today's date.

### Notes (no change needed to merge)
- **N1 (for Param, rule 9) — a product taken down keeps being charged.** If a sponsored product stops being `live`
  (paused, rejected or delisted) after the start, the job still charges ₹200 a day. The apps cannot show it. The PRD and
  decision 0036 do not say what happens then. Recommendation: pause the placement that day with nothing charged, the
  same as a short wallet. Not changed here, because that would be inventing a rule.
- **N2 (for Param) — a placement stopped today disappears at once, but today's ₹200 stays.** Decision 0036 §3 keeps
  today's charge. `sponsored()` shows only `active` campaigns, so the stopped ad is not shown for the rest of the paid
  day. The code comment says "it is already running". Either show it until midnight, or tell the brand on the Stop
  button ("today's ₹200 is not refunded and the ad stops now").
- **N3 — day 1 is a full day whenever you start.** A start at 11:55 pm pays ₹200 for 5 minutes. This is decision 0036
  §2 as written. Worth a line on the start screen.
- **N4 — `bill_ads` count.** It counts a day another run already charged as "charged". This is only the return value.
- **N5 — a paused campaign has no resume.** The brand starts a new one, which is allowed because only `active` blocks
  a start. Nothing is owed for the paused days.
- **N6 — `ad_days` has no `org_id`** (CLAUDE.md rule 5). Its RLS goes through `ad_campaigns`, and only `select` is
  granted, so isolation holds. Add the column if a later migration touches the table.
- **N7 — `ledger.post_entry` returns the existing entry when a key is used again.** It does not raise an error. 0050
  cannot reuse a key (campaign + date, under the row lock, with the `ad_days` primary key). But a test that moved
  `ad_days` rows back by hand recorded a "paid" day with no money taken. `checks_0050` no longer does that, and it now
  counts the ledger entries directly.
- **N8 —** the job holds each billed brand's wallet lock until the whole run ends. AI and WhatsApp actions for that brand
  wait a moment at 00:20. This is harmless at today's scale.

### What is on branch `review/money-pr2-0050` (from PR head `1bd0fe5`)
- `supabase/migrations/0052_sponsored_placements_fixes.sql` (B1, B2, S1, S2, L1). The number 0051 is taken by the 0049
  review branch.
- `db/tests/checks_0052.sql` (new). `db/tests/checks_0050.sql` now bills past days instead of future ones, and checks
  the ledger count.
- `specs/engage/SPEC.md`, `specs/engage/CHANGELOG.md`, `specs/engage/tests/plain-english.md`, and this report.
- 0052 itself is money code and needs its own fresh review before merge (rule 8). No PR was opened. Nothing was approved
  or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0049 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0049_reserve_unspent_replace_credit.sql` or `db/tests/checks_0049.sql`. Reviewed at PR head
`186f126`. Decisions 0028, 0034 and 0035 were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass, before and after 0051).
- A throwaway local Postgres with every migration and every existing check as fixtures. Each scenario ran end to end
  through the real `pack_returns` / `send_return` / `inspect_return` / `recover_due` / `run_day30`, in a rolled-back
  transaction.
- qapda-qa: one **read-only** query (`begin transaction read only … rollback`) to check the backfill. Nothing was
  changed there, and `remote-qa.sh` was not run.

### Verdict: **OK after fixes.**
- 0049 closes K1 for the normal case. Two gaps bring K1 back, and the fixes are in migration **0051** on branch
  `review/money-pr2-0049`:
  - L1: a cancelled Refund box.
  - L3: a Replace credit spent on goods with a lower brand rate.
- 0051 is money code, so it needs its own short fresh review.
- L2 is open for Param. He has to choose a rule (rule 9), so no code was changed for it.

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| K1's example (fee ₹300, two ₹120 pieces, one accepted for Replace, ₹180 due, replacement, day 30) | Reserve ₹240 after the Replace. The due recovery takes **₹60, not ₹180**, and ₹120 stays a due on the balance. Day 30 takes ₹240, the fee ends at ₹0, and the **shortfall due is ₹0**. |
| Credit → ordered → dispatched → received → day 30 | Reserve is ₹240 at every step: unspent ₹120, then the order ₹120, then the piece on the way ₹120, then the piece held ₹120. Each is counted once, because credit used is counted against all replace orders that are not cancelled, in whatever state they are. |
| Left-over refill money used first | Credit used = max(replace orders' brand cost − refill money left, 0). This is the same order as `run_day30` and 0047. Refill-only credit shows unspent ₹0, and day 30 takes nothing from the fee. |
| Cancelled replacement | The credit comes back (sub-order `cancelled`). |
| Exit | When an exit return exists, or the shop has exited, unspent = ₹0, so the exit refund can use that fee (0034 §3). Replacements already ordered or on the way stay reserved through `fee_goods_not_received_by_kind`, so an exit refund cannot take fee they need. |
| `inspect_return` re-created | The diff against 0045 adds only the `fee_brand` sum, the `fee_left_paise` column and the audit field. Unchanged: exit refund, refill reversal, `refill_left_paise`, keys `return-refund:` / `return-refill:`, `for update` and the `shop-balance` lock. |
| Backfill | Accepted brand cost − refill part, Replace returns only. On qapda-qa (one past return) `fee_left` = ₹1,000. The ₹2,396 MRP credit is fully spent, so unspent = ₹0. Correct. |
| Grants / locks | `unspent_fee_credit` is executable only by `postgres` and `service_role`. `fee_reserved` and `fee_free` stay closed, and `inspect_return` keeps `authenticated`. No new lock: the helpers are `stable` reads inside one statement, so there is no lock cycle. |
| Decisions | No entry is posted, so 0027 (gateway) and 0028 (no referral) are untouched. Payout approval is untouched (0034 §4). |

### Findings

#### L1 — must fix (fixed in 0051). A cancelled Refund box releases the Replace credit for good
`0049:24`: `exists (… purpose = 'exit')` also counts an exit return that is `cancelled`.
- Example (reproduced):
  1. Fee ₹300, two ₹120 pieces A and B.
  2. A is accepted for Replace.
  3. The shop packs a Refund box with B, then cancels it. Unspent credit is now ₹0, so ₹180 is free.
  4. A ₹180 due is recovered from the fee. The fee is now ₹120.
  5. The ₹120 replacement arrives.
  6. Day 30: B ₹120 + replacement ₹120 = ₹240, but the fee has ₹120. **A new ₹120 due.**
- Fix (0051): `orders.shop_exiting` ignores cancelled exit returns. In the same example the recovery takes ₹60 and the shortfall is ₹0.

#### L2 — should fix, **Param to decide**. A shop can still place a Replace order after its exit has started
`0026_upgrade.sql:143` (`place_replace` has no exit check). 0049 releases the credit when an exit starts, but the
shop can still spend it.
- Example (reproduced):
  1. Fee ₹300. A is accepted for Replace, and B is on its way back in a Refund box.
  2. A ₹180 due is recovered (it may: the credit is released). The fee is now ₹120.
  3. B is inspected and the exit refund is ₹120. The fee is now ₹0.
  4. The shop still has ₹300 of Replace credit and orders a ₹120-brand replacement.
  5. **Day 30: a new ₹120 due.**
- Options:
  - (a) Refuse Replace once an exit return is open (not cancelled) or the shop has exited (recommended). This fits
    0034 §3: unused credit is lost on exit. Note that `checks_0021` has a shop that sends a Refund box and then places
    a Replace order, so today's tests allow it.
  - (b) Keep the credit reserved until the shop's status is `exited`. This cuts exit refunds, which works against 0034 §3.
  - (c) Accept it: day 30 turns the gap into a due.

#### L3 — should fix (fixed in 0051). Credit is spent in MRP but reserved in brand cost, so part of the fee stays locked with nothing left to buy
`0049:27-31`. `place_replace` limits orders by MRP credit (`replace_credit`). 0049 counts what is left by brand cost.
- Example (reproduced):
  1. Three ₹200 MRP pieces (₹100 brand each) are accepted for Replace: ₹600 MRP credit, ₹300 brand cost.
  2. The shop orders two ₹300 MRP pieces (₹120 brand each). That uses all ₹600 of credit, but only ₹240 of brand cost.
  3. **₹60 stays reserved until the shop leaves.** A due recovery cannot use it, and "My fee" shows ₹60 less free.
- The same happens when one brand cancels its part of a multi-brand Replace order (see L4).
- Fix (0051): unspent is capped at half the MRP credit still open. A brand rate is at most 50% of MRP (`brand_rate_cap`),
  so no replacement the shop can still order needs more. With the cap, ₹0 stays reserved.
- `checks_0049` cancelled only the sub-order and left the parent order `placed`. It now cancels the parent too, as
  `cancel_sub_order` does for the last sub-order.

#### L4 — pre-existing, should fix in orders (no change here). One brand cancelling its part of a Replace order does not give back the MRP credit
`0021_returns.sql:257-258`: `replace_credit` counts `b2b_orders.total_mrp_paise` for orders that are not cancelled.
`cancel_sub_order` cancels the parent order only when its last sub-order is cancelled.
- Example: a ₹600 Replace order split across two brands, ₹300 each. One brand cancels. The shop's credit stays at ₹0
  instead of ₹300.
- Fix: count the MRP of sub-orders that are not cancelled.

#### L5 — nit, no change. A replacement piece sent back for Replace is counted as fee-funded
`0049:16` (the `else` branch). A replacement that left-over refill money would pay for becomes `fee_left` when it
comes back.
- Example: ₹120 is over-reserved until the next replacement is ordered. Day 30 still takes ₹0 from the fee.
- This errs on the safe side and matches how 0034 §2 treats a replacement on exit.

#### L6 — nit, no change (Param's rule). A replacement with a higher brand rate than the returned pieces is not fully covered before it is ordered
- Decision 0035 reserves the returned pieces' brand cost.
- Example: a ₹120 piece is replaced by a ₹150 one. Between acceptance and ordering, a due recovery can take fee that
  the extra ₹30 needs. At day 30 that becomes a ₹30 due.
- Same size of risk as K3 (orders are placed without the shop lock).

#### L7 — nit, no change. The backfill uses the catalog brand rate, not `piece_cost`
`0049:16-19`. The backfill uses the current catalog brand rate, while the rest uses the locked rate from `piece_cost`.
On qapda-qa both give ₹1,000 for the one past return, so nothing differs.

Rule 2: 0049 did not update `specs/ledger/SPEC.md` or the plain-English tests. Added on this branch.

### What is on branch `review/money-pr2-0049`
- `supabase/migrations/0051_replace_credit_exit_fixes.sql` (L1, L3) and `db/tests/checks_0051.sql`. The checks fail
  without 0051 and pass with it.
- `db/tests/checks_0049.sql`: the parent order is cancelled too (see L3).
- `specs/ledger/SPEC.md`, `specs/ledger/CHANGELOG.md`, `specs/ledger/tests/plain-english.md` (lines 16–18), and this report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`. 0050 was not used.

Open for Param: L2 (once a shop has started to leave, should Replace orders be refused?).

## Review of 0051 / 0052 / 0053 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0051_replace_credit_exit_fixes.sql`, `0052_sponsored_placements_fixes.sql`,
`0053_replace_credit_by_brand_part.sql` or their checks. Reviewed at PR head `5ce413f`, against decisions 0034–0037 and
the findings of "Review of 0049" and "Review of 0050". Param's decisions were not reopened. L2 (Replace after an exit has
started) stays open for Param and was not decided here.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass), before and after the fix.
- A throwaway local Postgres with every migration and every check as fixtures. Races were run with two psql sessions:
  session A held its transaction open for 2 s while session B ran. Nothing was run against qapda-qa.
- `checks_0054.sql` fails on 0053 alone ("a packed exit box does not release the credit yet") and passes with 0054.

### Verdict: **OK after fixes.**
- **0051 — OK after fix.** L3 is closed. L1 is closed only for a box cancelled *before* a due recovery. If the due is
  recovered while the Refund box is still packed, and the box is then cancelled, K1 comes back (M1, must fix). Fixed in **0054**.
- **0052 — OK to merge; one fix recommended.** B1, B2, S2 and L1 are closed: the races were reproduced and now come out
  right. S1 is closed for future dates. A past date can still be charged for a day the ad was never shown (P1, should fix). Fixed in **0054**.
- **0053 — OK to merge.** L4 is closed. It adds no new risk to the fee reserve. Nits only.
- **0054 is money code**, so it needs its own short fresh review before merge (rule 8).

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| L1 (0051), box cancelled first | Same example as the 0049 review: the box is cancelled, then a ₹180 due is recovered. The recovery takes ₹60, and the shortfall at day 30 is ₹0 (`checks_0051`). |
| L3 cap (0051, 0053) | `catalog.skus` enforces `brand_rate_paise * 2 <= mrp_paise`, and order lines take their brand rate and MRP from the SKU. So no replacement the shop can still order needs more brand cost than ⌊open MRP credit / 2⌋. The cap never under-reserves. Mixed fee and refill credit: refill money is used first, and the cap is an upper bound on the fee part. Rounding (`/2` floors) is safe for the same reason. |
| L4 (0053) | `replace_mrp_used` adds up the MRP of brand parts that are not cancelled. Both whole-order cancel paths (`0014:320-322`, `0020:272-275`) cancel every sub-order with the parent. `cancel_sub_order` cancels the parent only when the last part goes. Example: a ₹600 order split across two brands, one brand cancels → ₹300 of credit comes back. The fee reserve cap rises with it: with fee-funded credit of ₹300 and ₹120 of brand cost still ordered, the reserve is least(₹180, ₹150) = ₹150. That covers any ₹300-MRP replacement still to come. The parent total equals the sum of its parts (`0021:322-324`). |
| B1 (0052), two Starts at once | Session A started and held; session B started 0.5 s later. B waited on the per-product lock, then got "This product already has a running placement". Result: **1 campaign, ₹200**. The partial unique index backs this up. |
| B2 (0052), Stop during the job | A held `stop_ad` open while B ran `bill_ads()`. B waited on the row lock, then saw `stopped`. Result: **₹0 charged**, 0 days. |
| B2 (0052), two job runs at once | A 2-day placement with 1 day charged. A ran the job for one date and held; B ran it for another date. Result: **exactly 2 days in all**; the two runs together took ₹200 (one day), not ₹400. (Run before 0054; with 0054 the past date is refused too.) |
| S2 (0052) | `count_views` uses `for update skip locked` and never waits. `bill_ads` locks in `id` order. |
| Lock order | Shop side: `shop-balance` advisory lock → reads only (0051/0053 add **no** lock; `unspent_fee_credit` is a `stable` read). Ads side: product advisory lock (only `start_ad`) → campaign row → wallet lock (`engage.spend`). No function takes the wallet lock and then a campaign or product lock. A new campaign's row is not visible to the job until it commits. No cycle. |
| Entries balance, keys | 0051/0053 post nothing. 0052 posts only through the reviewed `spend`, key `ad:<campaign>:<date>`, under the row lock plus the `ad_days` primary key. After the races, all journal lines net to 0. |
| Grants (`pg_proc.proacl`) | `shop_exiting`, `replace_mrp_used`, `unspent_fee_credit` and `charge_ad_day`: only `postgres` and `service_role`. `replace_credit` and `place_replace`: `authenticated` (each checks the role inside). `engage.today()`: `authenticated` (L1, returns only a date). `sponsored` and `count_views`: `anon` (unchanged). |

### Findings

#### M1 — must fix (fixed in 0054). A Refund box that is only *packed* releases the Replace credit; recovering a due and then cancelling the box brings K1 back
`0051_replace_credit_exit_fixes.sql:16`: `status <> 'cancelled'` also counts a box that is only `packed`. A packed box can still be cancelled (`orders.cancel_return` accepts only `packed`).
- **Reproduced:**
  1. Fee ₹300, two ₹120 pieces A and B. A is accepted for Replace. Reserve ₹240, free ₹60.
  2. The shop packs a Refund box with B and does not send it. Unspent credit drops to ₹0, so ₹180 is free.
  3. Staff recover a ₹180 due, and **₹180** is taken. The fee is now ₹120.
  4. The shop cancels the box. Reserve ₹240, but the fee is ₹120.
  5. Day 30 (B + the ₹120 replacement): **a new ₹120 due**. This is the same harm as L1, with the steps in a different order.
- **Fix (0054):** the shop counts as leaving once an exit box is `sent` or `inspected`, or the shop has `exited`. The
  exit refund is paid at inspection, after sending, so it does not change. In the same example the recovery takes
  **₹60**, and after the cancel the fee (₹240) still covers both pieces. `checks_0049` and `checks_0051` now send their
  exit box. This matches the plain-English test 17 that was already written ("once a Refund box is really on its way").
  It is a correction to when "starts an exit" happens, not a new rule. Param may still want to see it (see the comment on PR #2).

#### P1 — should fix (fixed in 0054). `bill_ads(<past date>)` charges a day on which the ad was never shown
`0052_sponsored_placements_fixes.sql:30` allows any date from the start day up to today. `sponsored()` (`0050:130`)
shows a placement only when *today* is paid, so a past day that is charged later was never shown.
- **Reproduced:** the 00:20 job fails one night, and staff re-run it the next morning for yesterday. A 5-day placement is
  charged **₹200 for yesterday**, which was never shown, and one of its 5 days is used up. The brand gets 4 days shown for ₹1,000.
- **Fix (0054):** `charge_ad_day` charges only `engage.today()`. `start_ad` and the job always pass today, so nothing
  else changes. A missed night simply goes unbilled. `checks_0050` and `checks_0052` no longer bill past days: they use
  test rows for earlier nights, with no money moved.

#### N1 — nit, no change. `unspent_fee_credit` brand sum does not exclude a cancelled parent order
`0053:66-67` (and `0051:25-26`) filter `s.status <> 'cancelled'` only, while `replace_mrp_used` also checks the parent.
This is harmless today, because every path that cancels a parent also cancels its sub-orders. Align the two if the function is touched again.

#### N2 — nit, no change. `checks_0053` mostly restates the formula
`checks_0053.sql:9,11` compare `replace_mrp_used` with the same query. Only line 12 tests the behaviour, and it does
not go through `cancel_sub_order` or `replace_credit`. It is enough for this small change. A real two-brand cancel
would be a stronger test.

#### N3 — nit. In SQL, `assert a() and b()` does not run `a()` first
For example `checks_0052.sql:32`. Postgres may evaluate `ledger.balance` before the charge. It does not break that
check (the charge returns false), but a check written the same way in `checks_0054` failed until it was split. New
checks split such asserts.

#### N4 — rule 2 (fixed on this branch). 0053 did not update `specs/orders/SPEC.md`
Added: `replace_credit` counts brand parts. The ledger and engage specs, changelogs and plain-English tests are updated for 0054.

Unchanged and still for Param: **L2** (refuse Replace once an exit box is sent?), and 0050 **N1/N2** (a product taken
down is still charged; a stopped ad disappears at once although today's ₹200 stays).

### What is on branch `review/money-pr2-0053` (from PR head `5ce413f`)
- `supabase/migrations/0054_money_review_0051_0053_fixes.sql` (M1, P1) and `db/tests/checks_0054.sql`.
- `db/tests/checks_0049.sql` and `checks_0051.sql` (the exit box is sent). `checks_0050.sql` and `checks_0052.sql` (no past-day billing).
- `specs/{ledger,engage,orders}/SPEC.md`, the CHANGELOGs, the plain-English tests, and this report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0054 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0054_money_review_0051_0053_fixes.sql`, `checks_0054.sql` or the changed `checks_0049`–`0052`.
Reviewed at PR head `65cca25`, against decisions 0034–0037 and findings M1 and P1 of "Review of 0051 / 0052 / 0053".
Param's decisions were not reopened. **L2** (Replace after an exit has started) is still open for Param and was not decided here.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass) at `65cca25`, and again with 0055.
- A throwaway local Postgres with every migration and check as fixtures, plus new scenarios (below). Nothing was run against qapda-qa.
- `checks_0055.sql` fails on 0054 alone (both scenarios reproduced first) and passes with 0055.

### Verdict: **OK to merge.** 0054 closes M1 and P1 and needs no change.
Two should-fix items in the ads job were found (Q1 pre-existing since 0050, Q2 from 0052). Neither is caused by 0054.
The fix is migration **0055** on branch `review/money-pr2-0054`. Recommended before the `engage.ads` switch is first
turned on. 0055 is money code, so it needs its own short fresh review (rule 8).

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| M1: packed then cancelled box | `checks_0054` repeats the review's example: fee ₹300, pieces A (Replace) and B. Exit box with B packed: credit still reserved (₹120), so a ₹180 due recovers **₹60**. After the cancel, reserve ₹240 = fee ₹240. Day 30 has no gap. |
| A sent box cannot be cancelled | `orders.cancel_return` (`0021_returns.sql:197`) refuses anything not `packed`. Nothing redefines it later. No code sets a `sent` or `inspected` return back to `packed` (only `inspect_return` updates status, sent → inspected). Ran it: "This return is already sent". |
| `shop_exiting` only goes from false to true | Before 0054, cancelling a packed box could flip it back to false and *raise* the reserve. That is the M1 harm. Now only packed → sent (and org → `exited`) change it, and both only *lower* the reserve. `send_return` takes no `shop-balance` lock. That is safe: a due recovery running at the same moment sees the old, higher reserve and takes less, never more. |
| Exit refund still right | Scenario: fee ₹300, A (MRP ₹300, brand ₹120) accepted for Replace, B kept. Packed exit box: reserved ₹240, free ₹60. Sent: credit released, reserved ₹120 (B, still open), free ₹180. Inspected: refund **₹150** (half of B's ₹300 MRP, below the free ₹180). Fee left ₹150, reserve ₹0. Unused Replace credit is not refunded (0034 §3). Refill pieces still get their refill price back (0049 path, unchanged). The refund is computed while the box is `sent`, so `shop_exiting` is already true. Same result as under 0051. |
| P1: today only | `charge_ad_day:29` refuses `d <> engage.today()`. `engage.today()` is `now()` in IST, and `now()` is fixed for the whole transaction. So `start_ad` and the 00:20 job (one transaction each, default `d = today()`) always pass exactly the day that the check compares against, even when the call crosses midnight. A `start_ad` at 23:59 IST charges that day. The 00:20 job then finds the next day unpaid and charges it once. A start between 00:00 and 00:20 charges today, and the job sees the `ad_days` row and skips. Nothing can be charged twice: the row lock, the `ad_days` primary key and the key `ad:<campaign>:<date>` are all unchanged. |
| Changed checks | `checks_0049`/`0051` now send the exit box (inserted as `sent` in 0049, via `send_return` in 0051). `checks_0050`/`0052` insert test `ad_days` rows for earlier nights with no money moved, and count ledger entries directly. They test the same things as before. |
| Entries, keys, grants, locks | 0054 posts nothing. `shop_exiting` and `charge_ad_day`: only `postgres` and `service_role` (`pg_proc.proacl`). 0054 adds no lock. Lock order is unchanged: shop-balance → reads; product → campaign → wallet. All journal lines net to 0 after every check and scenario. |

### Findings

#### Q1: should fix, pre-existing since 0050 (fixed in 0055). With ads switched off, the 00:20 job still charges every running placement
`0052_sponsored_placements_fixes.sql:61-77` (`bill_ads`) never checks the switch `engage.ads`. `sponsored()` (`0050:130`) does, so nothing is shown.
- **Reproduced:** a 5-day ₹200/day placement is running. QAPDA turns `engage.ads` off (to pause the feature, or because of a problem). The next night the job takes **₹200** from the brand's wallet and uses up one of its 5 days. `sponsored()` returns nothing. With 30 running placements and the switch off for 5 days, that is **₹30,000** charged for ads nobody saw. This is the same harm P1 fixed (a charge for a day not shown).
- **Fix (0055):** the job charges nothing while the global switch is off. The placement stays `active` and unbilled, and no bought day is used up. It is charged again from the day the switch is back on. No money moves, so no rule is invented. If Param would rather *pause* placements when ads are switched off, that is a one-line change.

#### Q2: should fix, small (fixed in 0055). A staff run of `bill_ads(<another date>)` can end a placement that is paid for today
`0052:68-71`: when every bought day is paid, a run for date `d` ends the placement if no day `d` is recorded. For any date other than today this is wrong.
- **Reproduced:** a 2-day placement, paid for yesterday and today (₹400). Staff re-run the job for an earlier date (the "missed night" case from P1). The placement is set `ended` and disappears for the rest of today, which was **₹200 paid and not shown**. A run for tomorrow does the same.
- **Fix (0055):** only today can be charged (0054), so `bill_ads` now does nothing at all for any other date (returns 0).

#### N1: nit, no change. A paid day is not shown from 00:00 to 00:20 IST
`sponsored()` needs today's `ad_days` row, and the job writes it at 00:20. Each paid day shows for about 23 h 40 min. This is harmless (the night is low traffic). Worth knowing if a brand asks.

#### N2: nit, no change. The `created_at` test in `charge_ad_day:29` is now redundant
Today is never before the start day, so `d < created_at date` can no longer be true once `d = today`. It is harmless.

#### N3: nit, housekeeping. `apps/customer/tsconfig.tsbuildinfo` is tracked in git and changed in `65cca25`
It is a build cache (412 KB), not code. Suggest untracking it and adding `*.tsbuildinfo` to `.gitignore` in a later
commit. It has no effect on money.

Still open for Param (unchanged): **L2** (refuse Replace once an exit box is sent?). From 0050: **N1** (a product taken
down is still charged) and **N2** (a stopped ad disappears at once, although today's ₹200 stays).

### What is on branch `review/money-pr2-0054` (from PR head `65cca25`)
- `supabase/migrations/0055_money_review_0054_fixes.sql` (Q1, Q2) and `db/tests/checks_0055.sql`.
- `specs/engage/SPEC.md`, `specs/engage/CHANGELOG.md`, `specs/engage/tests/plain-english.md` (tests 8 and 9), and this report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0055 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0055_money_review_0054_fixes.sql` or `checks_0055.sql`. Reviewed at PR head `a116c0a`,
against decision 0036 and findings Q1 and Q2 of "Review of 0054". Param's decisions were not reopened. **L2**, and
ads **N1** (a product taken down is still charged) and **N2** (a stopped ad disappears at once), are still open for Param
and were not decided here.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass) at `a116c0a`, and again with 0056.
- A throwaway local Postgres with every migration and check as fixtures. Scenarios ran inside rolled-back transactions,
  with `engage.today()` replaced for the transaction so that several nights could be played in a row. Nothing was run
  against qapda-qa.
- `checks_0056.sql` fails on 0055 alone (R1 reproduced first) and passes with 0056.

### Verdict: **OK to merge.** 0055 closes Q1 and Q2 and needs no change.
One should-fix gap was found next to it, in `start_ad` (R1, pre-existing since 0050, not caused by 0055). The fix is
migration **0056** on branch `review/money-pr2-0055`. Recommended before `engage.ads` is turned on for anyone, including a
single pilot brand. 0056 is money code, so it needs its own short fresh review (rule 8).

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| Q1: switch off → no charge | `0055:19` reads the global `engage.ads` row directly (not `config.switch_on`, which would let the staff member's or cron's own org rows count). The job returns 0 before it touches any placement: no charge, nothing ended, no `ad_days` row. Played 10 nights: a 5-day ₹200/day placement, paid day 1 and day 2, switch off on day 2 at 10:00, back on day 6 at 09:00. Nights 3–6 charged nothing. Nights 7, 8, 9 charged one day each. Night 10 ended it. Total **₹1,000 = exactly the 5 days bought**. Paid days are 1, 2, 7, 8, 9, and each was shown on the day it was paid for. |
| No back-charging, no lost day | Only today can be charged (0054), so the off days are never charged later. Bought days are counted from paid `ad_days` rows, not from the calendar, so no bought day is used up while off. A placement whose days are all paid stays `active` while ads are off and ends at the first night after they are back on. |
| Switch back on in the day | The 00:20 job had already returned 0, so today is unpaid and `sponsored()` hides it (no charge, nothing shown). If staff run `bill_ads()` after switching on, today is charged once (₹200) and shown at once. A second run charges nothing. Checked. |
| Q2: another date | `0055:18` returns 0 for any date that is not today, `null` included, before anything else. A 2-day placement paid for yesterday and today stays `active` and is still shown after runs for 3 days ago and tomorrow. The "end a finished placement" branch now only runs for today, and then only if today is unpaid. |
| Nothing charged twice | Unchanged: the campaign row lock in `charge_ad_day`, the `ad_days` primary key (campaign, day) and the unique ledger key `ad:<campaign>:<date>` (`journal_entries_idempotency_key_key`). Two runs at once: the second waits on the row lock, then sees today's row and charges nothing. |
| Entries, keys, grants, locks | 0055 posts nothing itself. Every journal entry nets to 0 after every check and scenario. `bill_ads`: `postgres`, `authenticated` (staff-only check inside), `service_role`; not `anon`, not `public`. `charge_ad_day` stays `postgres` + `service_role` only. 0055 takes no new lock. It reads one config row and keeps the order product → campaign row → wallet. The "ended" update locks only the campaign row. |

### Findings

#### R1: should fix, pre-existing since 0050 (fixed in 0056). A brand switched on by itself pays day 1 for an ad customers cannot see
`0052_sponsored_placements_fixes.sql:45` (`start_ad`) asks `config.switch_on('engage.ads')`. That is true for a brand
QAPDA has switched on by itself (a per-organisation row, `0007_b2b_inventory.sql:35-42`), even while ads are off for everyone.
- **Reproduced:** ads off for everyone; QAPDA switches them on for brand A only (for example, to let one brand try them
  first). The brand owner buys a 5-day "Customer app" placement. **₹200 leaves the wallet at once.** Customers see nothing,
  because `sponsored()` (`0050:129`) uses the global switch for them. After 0055 the 00:20 job never charges a later day
  while ads are off for everyone. The placement freezes on day 1 and blocks that product from a new placement. With 10
  pilot brands that is **₹2,000 for ads nobody saw**. This is the same harm as Q1 and P1, a charge for a day not shown.
- **Fix (0056):** `start_ad` also needs the global `engage.ads` row on, the same test the job uses since 0055. A brand
  switched off by itself is still refused (unchanged). No money moves, so no rule is invented.

#### N1: nit, for Param with ads N2. Switching ads off in the middle of a day keeps that day's charge
The day was paid at 00:20 and is hidden from the moment the switch goes off. In the 10-night scenario, day 2 (₹200) was
shown only from 00:20 to 10:00. This is the same question as ads N2 (a stopped ad keeps today's ₹200). Not decided here.

#### N2: nit, no change. One shop switched off by itself still sees nothing, while the brand pays the full day
With ads on for everyone and one shop switched off (a per-organisation row), that shop's Store OS shows no sponsored
products, but customers and every other shop do. A "Shop" or "Both" placement is still charged ₹200 a day. This is only
a risk if QAPDA switches shops off one by one. It is worth knowing before using per-shop switches for ads.

#### N3: nit, no change. After ads are switched back on, today is shown only after the job runs
Today is unpaid, so nothing shows until the next 00:20 night, unless staff run the job once (`bill_ads()`). Written into
the SPEC so operations know.

Still open for Param (unchanged): **L2** (refuse Replace once an exit box is sent?). Ads **N1** (a product taken down is
still charged) and **N2** (a stopped ad disappears at once, although today's ₹200 stays). 0055's N1 above belongs with N2.

### What is on branch `review/money-pr2-0055` (from PR head `a116c0a`)
- `supabase/migrations/0056_money_review_0055_fixes.sql` (R1) and `db/tests/checks_0056.sql`.
- `specs/engage/SPEC.md`, `specs/engage/CHANGELOG.md`, `specs/engage/tests/plain-english.md` (test 10), and this report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0056 (27 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0056_money_review_0055_fixes.sql` or `checks_0056.sql`. Reviewed at PR head `2478638`,
against decision 0036 and finding R1 of "Review of 0055". Param's open questions were not reopened: **L2**, and ads
**N1** / **N2**, are still for Param.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass, including `checks_0056.sql`).
- A throwaway local Postgres with every migration and check. `checks_0056.sql` **fails on 0055 alone** (R1 reproduced)
  and passes with 0056. Nothing was run against qapda-qa.
- The `start_ad` body in 0056 was compared line by line with the 0052 version (the last one before it).
- Six switch combinations, each a brand owner starting a 3-day ₹200/day placement, before and after 0056, in a
  rolled-back transaction:

| Ads for everyone | Brand's own row | Before 0056 | After 0056 |
|---|---|---|---|
| off | none | refused, ₹0 | refused, ₹0 |
| **off** | **on** | **started, ₹200 charged (R1)** | **refused, ₹0** |
| on | on | started, ₹200 | started, ₹200 |
| on | **off** | refused, ₹0 | refused, ₹0 |
| on | none | started, ₹200 | started, ₹200 |
| row missing | none | refused, ₹0 | refused, ₹0 |

  Every journal entry still balanced after every case.

### Verdict: **OK to merge.** 0056 closes R1 and needs no change.

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| R1 closed | `0056:14-16`: `start_ad` now also needs the global `engage.ads` row (`org_id is null`) to be on. That is the same test `bill_ads` uses since 0055 (`0055:19`), and the same switch customers see through `sponsored()`. A missing global row counts as off (`coalesce(..., false)`). |
| Brand switched off by itself | Still refused, because `config.switch_on` stays in the test and is kept with `or not`. Checked: ads on for everyone, brand row off → refused, ₹0. |
| Nothing else changed | The only difference from 0052 is the switch test (plus a shorter comment on the lock line). Owner check, live product, placement, 1–60 days, the per-product advisory lock (0052 B1), one running placement per product, the rate locked into the row at start, day 1 charged through `charge_ad_day` → `engage.spend`, "not enough credits" message, audit and result are the same. |
| Grants | Before and after: `postgres`, `authenticated`, `service_role`. Not `anon`, not `public`. `create or replace` keeps them anyway; the restated lines change nothing. |
| Locks | The new test is a plain read of one config row, taken before the product lock. No new lock and no new lock order, so no cycle. The order stays product lock → campaign row → wallet. |
| Specs | `specs/engage/SPEC.md`, `CHANGELOG.md` and plain-English test 10 already describe the change (rule 2). |

### Findings

#### S1: nit, pre-existing since 0050, no change. A person in two brands uses either brand's own row
`config.switch_on` (`0007_b2b_inventory.sql:35-42`) looks at the per-organisation rows of every organisation the caller
belongs to, not just the brand named in `start_ad`. So someone who is owner of brand A (switched off by itself) and brand B
(switched on) could still start a placement for A. Ads are on for everyone in that case (0056 makes sure of it), so the
placement is shown and the ₹200 a day buys what it says. No money is lost. It only matters if QAPDA uses a brand's own
"off" row to keep that brand out of ads. Worth fixing only if that is ever how ads are run.

Still open for Param (unchanged): **L2** (refuse Replace once an exit box is sent?). Ads **N1** (a product taken down is
still charged) and **N2** (a stopped ad disappears at once, although today's ₹200 stays).

### What is on branch `review/money-pr2-0056` (from PR head `2478638`)
- This report only. No new migration was needed. No PR was opened. Nothing was approved or merged, and nothing was
  pushed to `claude/keen-tesla-679xam`.

## Review of 0057 (28 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0057_param_rules_replace_ads.sql`, `checks_0057.sql` or the change to `checks_0021.sql`.
Reviewed at PR head `1e3bd15`, against decisions 0034–0038. Param's answers in 0038 were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass) at `1e3bd15`, and again with 0058.
- A throwaway local Postgres with every migration and check as fixtures. Scenarios ran inside rolled-back transactions.
  Nothing was run against qapda-qa.
- Each 0057 function was compared line by line with the last version before it: `place_replace` (0026),
  `charge_ad_day` (0054), `sponsored` (0050).

### Verdict: **OK after fixes.** 0057 does what Param decided. One should-fix (S1) appears next to it: stop and restart on the same day charges today twice. The fix is migration **0058** on branch `review/money-pr2-0057`. 0058 is money code, so it needs its own short fresh review (rule 8).

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| Replace closed on exit | `0057:15`. This is the only line that differs from 0026. It uses `orders.shop_exiting` (0054), which is true for an exit box `sent` or `inspected`, or for an organisation `exited`. Played on shop F: exit box `packed` → passes the check; `sent` → refused; `inspected` → refused (`checks_0021`); `cancelled` → passes; organisation `exited` → refused. The check runs before any read of credit and before any lock, so a refused call writes nothing. |
| `checks_0021` change | Sound. The new block asserts the refusal while F's exit box is `inspected`. The box is then set to `cancelled` only for the Replace block and put back to `inspected` straight after. That is the status it had before (inspected at line 85). `orders.returns` has no triggers, and nothing in the Replace block posts money (asserted: no `refill_paid` for Replace orders). The credit asserted is the same ₹1,200 as before 0057. Later checks therefore see the same state as before 0057. |
| Product taken down → paused, no charge | `0057:36-39`. The test comes after the "already paid today", "not active", "all days used" and "today only" tests, and before `engage.spend`. So a takedown pauses only tonight's charge, never a past or future date. Wallet unchanged, no `ad_days` row, no journal entry (`checks_0057`, and checked by hand). The `products` status check allows only `draft`, `live` and `archived`, so "not live" covers every takedown. |
| Stopped ad shows until midnight, never charged again | `0057:52-58`. `sponsored()` lists `stopped` only with an `ad_days` row for today, so it shows only if today was paid, and stops at midnight IST. `bill_ads` loops over `active` only. `charge_ad_day` returns at `status <> 'active'` for a stopped placement. So no further day is charged. |
| Not shown while not live | `sponsored()` now also needs the product `live`. A takedown in the middle of the day hides it at once (checked). |
| Entries, keys, grants, locks | 0057 posts no new kind of entry. Every journal entry nets to 0 after every check and scenario. The key stays `ad:<campaign>:<date>`. Grants did not change. `place_replace`: `postgres`, `authenticated`, `service_role`. `charge_ad_day`: `postgres`, `service_role`. `sponsored`: `anon`, `authenticated`, `service_role` (read only). No new lock. The takedown test is a plain read of `catalog.products`, and the pause updates the campaign row already locked. The order stays product → campaign → wallet, so there is no cycle. |

### Findings

#### S1: should fix (fixed in 0058). Stop and restart on the same day charges today twice and lists the product twice
`0056_money_review_0055_fixes.sql:22` (`start_ad`) refuses a second placement only if one is `active`. Since 0057 a
`stopped` placement paid for today is still running until midnight, so a new one for the same product is allowed.
- **Reproduced:** a brand starts a 3-day placement at ₹200/day (₹200 charged), stops it at noon, and presses Start again for
  the same product. **Another ₹200 is charged for the same day**, so ₹400 is paid for one day. `sponsored('customer')` lists
  the product twice. Every entry balances, but the brand pays twice for one day of display. The double charge was possible
  before 0057 too. 0057 makes it plainly a double payment, because both placements now show at once.
- **Fix (0058):** `start_ad` also refuses while a `stopped` placement for that product has today paid: "This product is
  already shown until midnight (today is paid) — start the new placement tomorrow". This is checked under the same
  per-product lock, with no new lock and no money moved. From tomorrow it can start (`checks_0058`). `checks_0058`
  **fails on 0057 alone** and passes with 0058. If Param would rather let the new placement start at once and charge it from
  tomorrow, that is a different rule and is his to choose. The refusal is the change that invents nothing.

#### L1: nit (fixed on this branch). Specs not updated with 0057 (rule 2)
Only the CHANGELOGs mentioned 0057. `specs/engage/SPEC.md` (paused when not live, stopped shows until midnight, S1),
plain-English tests 11–13, and `specs/orders/SPEC.md` (Replace closed on exit) are now updated.

#### N1: nit, no change. Replace and the exit box can pass each other in the same moment
`place_replace` checks `shop_exiting` without a lock that `send_return` also takes. `send_return` (`0021:203`) locks only
the return row. If the owner presses "Send" on the exit box and "Place Replace" in the same instant, both can succeed.
The result is the state before 0057, which the fee reserve handles (0049/0051): the worst case is the day-30 due of L2.
This needs two clicks within milliseconds by the same shop. To close it, `send_return` would take the `shop-balance` lock
for exit boxes and `place_replace` would check after taking it. Not worth the risk to a reviewed money function now.

#### N2: nit, no change. A product taken down in the middle of the day keeps that day's ₹200
It was paid at 00:20 and is hidden from the takedown on. Decision 0038 §2 covers "that night's charge", so this is as decided.
It is the same as 0055 N1 (ads switched off in the middle of a day).

#### N3: nit, no change. Wording and view counts
An organisation already `exited` gets "Your Refund box is on its way…" (true, but odd). `count_views` counts only
`active`, so views of a stopped placement before midnight are not counted for the brand's report. Neither involves money.

### What is on branch `review/money-pr2-0057` (from PR head `1e3bd15`)
- `supabase/migrations/0058_money_review_0057_fixes.sql` (S1) and `db/tests/checks_0058.sql`.
- `specs/engage/SPEC.md`, `specs/engage/CHANGELOG.md`, `specs/engage/tests/plain-english.md` (tests 11–13), `specs/orders/SPEC.md` (L1), and this report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0058 (28 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0058_money_review_0057_fixes.sql` or `checks_0058.sql`. Reviewed at PR head `622020a`, against
decisions 0036 and 0038. Param's decisions were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (136 passed), `pnpm db:test` (all checks pass). Throwaway local Postgres only; nothing was run against qapda-qa.
- `start_ad` in 0058 was diffed against 0056: the only change is the new four-line check (`0058:21-24`).
- With 0058 removed, `checks_0058` fails ("FAIL: S1 stop and start on one day charged today twice"); with it, it passes.

### Verdict: **OK to merge.** S1 is closed. No should-fix or must-fix findings.

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| S1 closed | `0058:21-24`. A brand starts a 3-day placement at ₹200/day (₹200 charged), stops it, presses Start again the same day: refused, "already shown until midnight". Wallet down ₹200 once, not ₹400; product listed once. |
| Next day works | Once the stopped placement's paid day is not today (`engage.today()`, IST, the same date `sponsored()` and `charge_ad_day` use), a new placement starts and charges day 1 (`checks_0058`). |
| Nothing else changed | Global switch check (0056 R1), brand-owner check, live-product check, per-product lock (0052 B1), one-running-placement check and unique index, rate locked at start, day-1 charge through `charge_ad_day` → `engage.spend`, audit row: all byte-for-byte as 0056. |
| Grants | `start_ad`: `authenticated`, `service_role` (+ owner `postgres`), `security definer`, `search_path = ''`. Same as before. |
| Locks | No new lock. The new check is a plain read under the per-product lock already held. Order stays product → campaign → wallet; no cycle. A `stop_ad` racing the new start is refused either by the "active" check or by the new one (each statement sees committed state). |
| Entries balance | 0058 posts nothing new. A refused start writes nothing. Every journal entry nets to 0 after all checks. |

### Findings
#### N1: nit, no change. The refusal ignores where the placement shows
`0058:21`. A brand that stopped a "customer" placement today cannot start a "shop" one for the same product until tomorrow. This matches the existing rule of one running placement per product (0052), so it invents nothing. If Param wants a different placement allowed the same day, that is his rule to make.

#### N2: nit, no change. Test fixture moves the paid day back
`checks_0058:34` rewinds `ad_days.day` by one to simulate tomorrow. It only touches the check's own placement inside the throwaway database; fine for a test.

### What is on branch `review/money-pr2-0058`
- This report only. No migration was needed (no 0059). No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0060 (28 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0060_statements_disputes_reconciliation.sql` or `checks_0060.sql`. Reviewed at PR head `ca29948`,
against decision 0039 and PRD 20.5. Param's decisions were not reopened.

**How it was checked**
- `pnpm install`, `pnpm test` (138 passed; 139 with this branch), `pnpm typecheck`, `pnpm db:test` (all checks pass, before and
  after 0061). Throwaway local Postgres only; nothing was run against qapda-qa.
- `start_payout` was diffed against 0044 and `recover_due` against 0048 (no later migration redefines either): the only
  change in each is the one new `settle.disputed(...)` line (`0060:98`, `0060:119`). Approval threshold, second-person rule,
  shop-balance lock, balance re-check, due-date check, debt cap and fee-free cap are byte-for-byte unchanged. Grants carry over
  (`create or replace` keeps 0046's).
- Each reconciliation key was checked against the posting it must match: `pos:` + payment id (`0036:75`), `refill:` + order
  (`0020:201`), `due:` + statement (`0022:179`), `b2c-pay:` + order (`0023:228`), `wallet:` + recharge (`0029:63`). All match.
- With 0061 removed, `checks_0061` fails; with it, it passes.

### Verdict: **OK after fixes** (0061 on this branch). Holds, dispute window, staff-only rules and keys are right. One should-fix (S1) and three low findings, all fixed in 0061. Two questions for Param, no change made.

### What is right (checked, no change needed)
| Check | Result |
|---|---|
| Who sees lines | `settle.statement_lines` → `settle.can_see`: QAPDA staff, or owner / brand owner / accounts of that org (`can_act`, approved org, active membership). Another shop gets "Statement not found" (`checks_0060`). Only that party's `<party>_payable` account is read. |
| Which lines | Every line on the party's account with `occurred_at` after the previous statement's cutoff and up to this cutoff, the same `occurred_at <= cutoff` rule `ledger.party_balances` uses for the weekly run. |
| Window | 7 days from `settle.runs.created_at` (the run, as decision 0039 says), not from the cutoff. |
| One dispute | Primary key on `statement_id`, plus the statement row lock, so a second dispute (even after a decision) is refused. |
| Decide | `decide_dispute`: QAPDA staff only, open disputes only, written note, audit row. No money moves (corrections are reversing entries, as always). |
| Holds | Disputed payout: `start_payout` refused. Disputed due: `recover_due` refused. Both check after taking the statement row lock that `dispute_statement` also takes, so a dispute and a payout cannot pass each other. |
| Reconciliation | QAPDA staff only. IST day. Keys match every purpose (above). |
| Grants | Helpers (`party_lines`, `can_see`, `disputed`) revoked from public, `service_role` only. The four RPCs: `authenticated`, `service_role`, each checks the caller. All `security definer`, `search_path = ''`. |
| Locks | No lock cycle. `dispute_statement`: statement row → insert dispute. `start_payout` / `recover_due`: statement row → shop-balance advisory (as before). `decide_dispute`: dispute row only. `pay_due` / `due_paid`: statement row. Nothing takes them the other way round. |
| Entries balance | 0060 posts nothing. |

### Findings
#### S1: should fix (fixed in 0061). The lines do not add up to the statement
`0060:28-43`. The lines are what moved since the previous statement, but the amount is the balance at this cutoff less what
earlier open statements already cover (`settle.run_week`, `0044:89`). Example: last week the shop was owed ₹3,000 (statement A,
not yet paid). This week it sells ₹2,000 more. Statement B is ₹2,000, its lines +₹2,000. Fine. After A's ₹3,000 is paid, next
week's ₹1,000 statement shows lines −₹3,000 (payout) and +₹1,000 (sale), which sum to −₹2,000. The shop cannot see how
the lines make ₹1,000, so it disputes a correct statement, and the hold stops its payout until staff decide.
**Fix (0061):** `statement_lines` also returns `opening_paise` (balance at the previous statement's cutoff), `closing_paise`
(balance at this cutoff) and `on_earlier_statements_paise`. Then opening + lines = closing, and closing (−closing for a due) −
on earlier statements = amount. The CSV shows these as rows (`core/ledger/src/client.ts`). It is display only and does not touch the ledger.

#### R1: low (fixed in 0061). A due paid on the second try shows a false mismatch
`0060:148-159`. `pay_due` voids the first attempt and starts a new payment for the same statement (`0048:22-23`). Both carry
the key `due:<statement>`. Example: the shop starts ₹3,000 UPI, cancels, pays again, and it goes through. Reconciliation then
shows the cancelled ₹3,000 attempt as "ledger entry but payment not captured". Staff who see false alarms every day stop
reading the list. **Fix:** a payment that was not captured is flagged only if nothing was captured for the same purpose and
reference. POS is keyed by the payment itself, so it is unaffected.

#### R2: low (fixed in 0061). Reconciliation does not compare amounts
It only checks that an entry exists. A ₹500 wallet recharge whose entry recorded ₹400 would pass. Today every handler posts
the payment's own amount, so this is a safety net, which is the point of reconciliation. **Fix:** the entry's gateway money
(escrow debit plus gateway-fee debit, which is the full amount for all five purposes) must equal the payment. Otherwise it shows
"ledger entry amount differs from the payment".

#### W1: low (fixed in 0061). Rule 1: settle read payments' and the ledger's tables directly
`0060:150-151` read `payments.payments` and `ledger.journal_entries` from `settle`. Now it reads them through
`payments.decided_between`, `payments.captured_exists` and `ledger.entry_gateway_paise` (`service_role` only).

#### Q1: Param to decide, no change. The 3-day due date keeps running during a dispute
A ₹3,000 due made Monday (due by Thursday) and disputed Tuesday is held from recovery, as decided. But `settle.refill_blocked`
(`0022:208`) still blocks Refill after Thursday. If QAPDA decides "due stands" next Monday, staff can recover ₹3,000 from the fee
at once, and the shop never gets its 3 days after the decision. Whether the 3 days restart after a decision, and whether a
disputed due blocks Refill, are business rules. They are not in decision 0039, so this review leaves them for Param.

#### Q2: no change. A disputed due can still be paid by the shop (`pay_due`)
I decided this does not matter. Paying is the shop's own choice (for example, to unblock Refill), and no money is taken from
the fee without it. If QAPDA later decides for the shop, the correction is a reversing entry, as for any other mistake. Blocking
it would only keep Refill blocked longer.

#### N1: nit, no change. Exited shops and riders cannot open or dispute statements
`can_see` and `dispute_statement` use `can_act`, which needs an approved organisation, and the role list has no `rider`. A
shop that has just exited cannot open or dispute its final statement, and that is where disputes are most likely. Decision 0039
names only shops and brands. Whether exited shops and riders get access is for Param.

#### N2: nit, no change. Small edges
- A dispute raised after a payout was started does not stop it (the money is already going). That is as designed.
- `occurred_at` is the transaction's start time, so an entry whose transaction straddles a run's cutoff can land in the
  earlier statement's window after the fact. This takes milliseconds at the cutoff. The opening and closing balances from S1
  still tie for each statement.
- Any member of the org (e.g. a cashier) can read dispute reasons, the same as statements (`0022:92`).
- Reconciliation does not list payments still waiting (`created`), nor the separate `gw-fee:` entries for refill / due /
  wallet. These can be added with the Razorpay settlement report.

### What is on branch `review/money-pr2-0060` (from PR head `ca29948`)
- `supabase/migrations/0061_money_review_0060_fixes.sql` (S1, R1, R2, W1) and `db/tests/checks_0061.sql`. 0061 is money code and needs its own fresh review (rule 8).
- `core/ledger/src/client.ts` and `core/ledger/ledger.test.ts` (CSV opening / closing rows), `specs/ledger/SPEC.md`,
  `specs/ledger/CHANGELOG.md`, `specs/ledger/tests/plain-english.md` (tests 5–6), and this report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0061 (28 Nov 2026, fresh session — CLAUDE.md rule 8)

The reviewer wrote none of `0061_money_review_0060_fixes.sql` or `checks_0061.sql`. Reviewed at PR head `01a11e5` against
decision 0039 and "Review of 0060". Q1 (3-day due date during a dispute) is Param's and was not decided here.

**How it was checked**
- `pnpm install`, `pnpm test` (139 passed), `pnpm db:test` (all checks pass, including the new `checks_0061_review.sql`).
  Throwaway local Postgres only; nothing was run against qapda-qa.
- 0061 re-creates only `settle.statement_lines` and `settle.reconciliation`, and adds four read-only helpers. No posting,
  no `start_payout` / `recover_due` / `dispute_statement` / `decide_dispute` / `run_week` change, so holds, the 7-day window
  and staff-only rules are untouched. The helpers are `service_role` only; the two RPCs keep 0060's grants.
- `checks_0061_review.sql` (new): a brand, a shop and a rider over five real `settle.run_week` runs, with a statement paid, one
  voided, one part-recovered, and the shop going from payout to due. All 9 statements tie.

### Verdict: **OK to merge.** S1, R1, R2 and W1 are closed. No new findings above nit.

| Finding | Closed? | Evidence |
|---|---|---|
| S1 lines don't add up | Yes | `balance_at` uses `occurred_at <= at` and `party_lines` uses `> prev, <= cut`, so opening + lines = closing exactly (with `prev = -infinity` the opening is 0). Same filter as `ledger.party_balances`, which `run_week` uses, so closing (−closing for a due) − on earlier = amount. Example from the new check: shop due ₹3,000, ₹1,000 recovered, next due ₹2,000: opening −₹3,000, lines +₹1,000, closing −₹2,000, earlier ₹0. Rider: ₹50 then ₹30 then ₹10, with earlier ₹50 / ₹80 shown. Voided statement: the next one starts from its cutoff and picks up its money (earlier ₹0, amount = full balance). |
| R1 retried due | Yes | A not-captured payment is flagged only if nothing captured for the same purpose and reference. POS is keyed by payment id and keeps the old check. Recovery from the fee uses `recover:`, not `due:`, so it cannot hide or cause a flag. Refill pay method is fixed at placement, so a refill paid from balance has no gateway attempt. |
| R2 amounts | Yes | Escrow debit + gateway-fee debit on QAPDA accounts = payment amount for all five: POS `0036:72-74` (amount − fee + fee), refill `0020:194` (escrow = amount; its fee is a separate `gw-fee:` entry), due `0022:180`, B2C `0023:229-230`, wallet `0029:64`. Keys unchanged from 0060. |
| W1 walls | Yes | Same rows and keys as 0060 (`decided_between` = the old `decided_at` window, `entry_gateway_paise` is null exactly when the old `has_entry` was false). The only result changes are R1 and R2. |

#### N1: nit, no change. The amount check is on the total, not the fee split
`0061:35-36`. A POS entry with escrow ₹990 + fee ₹10 for a ₹1,000 payment whose real fee is ₹20 passes. The fee is QAPDA's own
cost (decision 0027), so no party is short. It can be added with the Razorpay settlement report.

#### N2: nit, no change. "On earlier statements" is worked out, not looked up
`0061:66` sets it to closing − amount, so it always ties. It is right (the total of open statements at the run), but it is
not a list of which statements. A back-dated entry posted after a run would move it. That is the cutoff edge already noted in N2 of 0060.

### What is on branch `review/money-pr2-0061` (from PR head `01a11e5`)
- `db/tests/checks_0061_review.sql` and this report. No migration (no fix needed, so no 0062).

## Review of 0063 (fresh session, 28 Nov 2026)
Scope: `supabase/migrations/0063_disputed_due_clock.sql` with `db/tests/checks_0063.sql`, against decision 0040 (Param's
"A" to Q1 above). PR head `ed3623d`. `pnpm install`, `pnpm test` (139 passed) and `pnpm db:test` (all checks passed, with
the new `checks_0064.sql`) were run locally. The qapda-qa database was not touched.

**Verdict: OK to merge.** The migration does what decision 0040 says. Nothing below changes money behaviour.

| Check | Result |
|---|---|
| Decision 0040 | A due under an open dispute does not block Refill (`0063:5-10`). Recovery was already held by 0060 (`0060:130`). On the decision, an open due gets `now() + 3 days` (`0063:25-27`), and `recover_due` refuses until then. |
| Part-recovered / paid due | Only `status = 'open'` is restarted. A part-recovered or paid due keeps its date, and a part-recovered one blocks Refill again as soon as the dispute is decided. A due is still `open` while the shop is paying (there is no `processing` state for dues, `0048:18`), so nothing is missed. Proven in `checks_0064.sql`. |
| Nothing from earlier lost | `refill_blocked`: the latest earlier version is `0022:208` (0061 did not re-create it). 0063 keeps it the same, plus `not settle.disputed`. `decide_dispute`: the latest earlier version is `0060:77` (0061 did not re-create it). It keeps the staff-only check, the row lock, the open-only check, the 5-character note and the audit. |
| Disputing forever | It is not possible. `settle.disputes` has one row per statement (primary key), and a second dispute is refused even after a decision (`0060:71`, proven in `checks_0064.sql`). There is a 7-day window from the run (`0060:69`). The weekly run raises a new due only for new debt (`0044:107`), so an old due is never reissued for a fresh dispute. The longest Refill stays open is as long as staff take to decide, plus 3 days. |
| Grants | `create or replace` keeps them: `refill_blocked` is internal only (`0022:330`), and `decide_dispute` is `authenticated, service_role`, staff-checked inside (`0060:165-166`). Both functions are `security definer` with `search_path = ''`. |
| Locks | `decide_dispute` locks the dispute row, then the statement row. `dispute_statement` locks the statement and only reads `disputes` (it never waits on that row). `pay_due`, `recover_due` and `start_payout` lock only the statement (plus the shop-balance advisory lock) and never lock `disputes`. There is no cycle. |
| Entries | 0063 posts nothing. |

### Findings
#### L1: low (fixed on branch). Spec and test script not updated (rule 2)
The commit changed `CHANGELOG.md` but not `specs/ledger/SPEC.md` or `specs/ledger/tests/plain-english.md`. **Fix:** I added a
SPEC line for 0063 and plain-English tests 7–8.

#### L2: low (fixed on branch). The checks did not cover the cases that must not change
`checks_0063.sql` covers only an open due. **Fix:** `db/tests/checks_0064.sql` (tests only, no migration). A ₹2,500 due with
₹1,000 already taken from the fee (part_recovered) and a paid ₹500 due are both disputed and decided. Both keep their
date, the paid one stays paid, and the part-recovered one blocks Refill again right after the decision. A second dispute is refused.

#### N1: nit, no change. The audit's `new_due_by` can differ from the date stored
`0063:29` logs `now() + 3 days`, but the stored date is `greatest(due_by, now() + 3 days)`. They differ only if staff ran
the settlement with a cutoff in the future. Logging the stored value would be exact. This does not affect money.

#### Q1: for Param, no change. Staff have no deadline to decide a dispute
While a dispute is open, that due neither blocks Refill nor is taken from the fee. Example: a shop disputes a ₹3,000 due.
If staff take three weeks to decide, the shop refills for three weeks and gets 3 more days after that. This is what
decision 0040 says. The shop cannot stretch it (one dispute, 7 days), but staff delay can. Param may want a target time
for deciding, or the Disputed statements list sorted oldest first. That is an operations choice, not a code rule.

### What is on branch `review/money-pr2-0063` (from PR head `ed3623d`)
- `db/tests/checks_0064.sql`, `specs/ledger/SPEC.md`, `specs/ledger/tests/plain-english.md`, `specs/ledger/CHANGELOG.md` and this report. There is no new migration.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0064 + Razorpay function (fresh session, 28 Nov 2026)
Scope: `supabase/migrations/0064_razorpay_orders.sql`, `db/tests/checks_0064_razorpay.sql`, `supabase/functions/razorpay/index.ts`,
`core/payments/src/index.ts` (`payWithRazorpay`) and its use in Store OS (`sell`, `cart`, `money`), Brand Panel
(`wallet/actions`) and the Customer app (`cart`). Read against decisions 0041 and 0027, `specs/payments/SPEC.md`, and
`payments.capture` as last re-created in `0035:11`, with `payments.void_if_open` (`0020:240`). Commit `f5be6e2`.
`pnpm install`, `pnpm test` (139 passed), `pnpm db:test` (all checks passed) and `pnpm typecheck` were run locally. The
qapda-qa database was not touched and Razorpay was not called.

**Verdict: Not OK to merge** (`f5be6e2` as it is). It cannot mark anything paid without real money, but a customer's
money can be taken and then forgotten (R1, R2). With migration 0065 and the function edits on `review/money-pr2-0064`,
it is fit to merge once 0065 has its own fresh review (rule 8) and Param has seen R6 and R7.

### What holds (no change needed)
| Check | Result |
|---|---|
| Forged answer | The function recomputes the HMAC-SHA256 of `order_id|payment_id` with the key secret and compares in constant time. A browser cannot make a valid signature without the secret. |
| Replay onto another QAPDA payment | `razorpay_order_id` must equal this payment's `gateway_order_id`, which is unique (`0017:121`), and the signature binds the Razorpay payment id to that order. Razorpay's own record must name the same order. `gateway_payment_id` is unique too (`0017:122`). Another payment's answer cannot be reused. |
| Amount / currency | Razorpay's record must show exactly `amount_paise` and `INR`. The order is created for the stored amount. Checkout's own amount is never trusted. |
| Order reuse | `attach_order` locks the row. It accepts only a `razorpay` payment still `created` whose order is the `order_pending_` placeholder. It is idempotent for the same id and refuses a second, different order (proven in `checks_0064_razorpay.sql`). Two `order` calls at once leave one attached order. The other caller gets an error, and its Razorpay order is never paid. |
| Failed / void capture | A Razorpay status other than `captured` (after capturing an `authorized` one) is refused. `payments.capture` refuses a `failed` row. |
| Caller | A valid login is required, and only `created_by` (the person who started the payment) can create the order or verify. This is defence in depth: even a stranger with a valid signed answer would only record the real payment. |
| Secrets | The key secret and service key are function secrets only. The browser gets only `key_id` (public by design). Nothing is logged. Razorpay's error description is echoed, which is harmless. |
| `payments.capture` on retries | It locks the row and returns without posting when already `captured`. Ledger idempotency keys (`gw-fee:`, `wallet:`, …) stop a double posting. |
| Grants | `attach_order` is `security definer`, `search_path = ''`, revoked from `public, anon, authenticated` and granted to `service_role` only (proven in the checks). `capture` and `fail` were already server-only (`0017:432`). `test_decide` stays mock-only. |
| Feature switch (rule 7) | Razorpay is used only when `config.settings.payment_gateway.mode = 'razorpay'`. In mock mode the test buttons remain. |

### Findings
#### R1: high (fixed on branch). Money taken for a closed payment was refused and forgotten
`payments.void_if_open` closes a payment when its order is cancelled (`0020:238`: "a late gateway confirmation is then
refused"). With Razorpay this can happen after the customer has paid. Two cases:
- The customer pays in Checkout (or UPI) while the order is cancelled.
- The customer pays twice on the same Razorpay order.

With auto-capture on the Razorpay account, the money is captured at Razorpay. The function then answers 409 `This
payment is already failed`, or `already captured`. Nothing records the money and nothing refunds it. Example: a customer
pays ₹1,299 for an online order that the shop declined a moment earlier. Razorpay holds the ₹1,299, QAPDA's books show
nothing, and there is no list to find it.
**Fix:** migration 0065 adds `payments.unmatched`, with one row per Razorpay payment. It has `org_id` and RLS, and only QAPDA staff can read it. The function also no longer captures an `authorized` payment whose QAPDA payment is closed (Razorpay releases an uncaptured
authorisation on its own). Nothing is posted to the ledger for unmatched money. Whether to refund it automatically is Q2.

#### R2: medium (fixed on branch). The "still open?" check was outside the lock, and a retry looked like a failure
The function read `status = 'created'` at the start, then called Razorpay (seconds), then `payments.capture`. A cancel in
between fell into R1. A retried verify after a successful one, such as a flaky network on the shop's phone, returned 409
`already captured`. The app showed an error and the cashier might take the money a second time.
**Fix:** `payments.capture_gateway(payment, gateway_payment, order_id, amount)` (service role only) locks the row. It
re-checks the order and the amount, then does one of three things:
- records the payment if it is still `created` (`'captured'`);
- answers `'already'` for the same Razorpay payment;
- otherwise writes a `payments.unmatched` row (`'unmatched'`).

The function answers 200 for `'captured'` and `'already'`, and a clear 409 ("do not pay again") for `'unmatched'`.
`payments.capture` itself is unchanged. Proven in `db/tests/checks_0065_review.sql`: wrong amount, wrong order and bad id
are refused. The first capture posts the recharge and fee once. A retry answers `already` with no second posting. A
second payment and a payment after cancel are listed once each, and nothing is posted for them. Grants are checked, and
a shop owner cannot read the list.

#### R3: low (fixed on branch). Two verify calls at once
If two verify calls run together, both capture at Razorpay. The second capture call fails ("already captured"), and its
error body was taken as the payment, so that caller got 402. **Fix:** the function reads the payment back from Razorpay
after capturing, and re-checks the order and amount.

#### R4: low (fixed on branch). Inputs were not type-checked
A non-string `razorpay_signature` (for example an array) could throw a 500. **Fix:** every input is now checked as a
string with a strict format before use:
- the payment id must be a uuid;
- `pay_…` for the Razorpay payment id;
- 64 hex characters for the signature.

The Razorpay payment id is also checked before it goes into a Razorpay URL.

#### R5: low (fixed on branch). "Payment window closed — nothing was charged" could be false
With UPI, the customer can pay in the UPI app and then close the window. The message now says: "If money already left
your account, do not pay again; check with QAPDA first".

#### R6: medium (open, for Param). The fee booked is the configured 2%, not Razorpay's real fee
`payments.capture` books `fee_bps` (default 200 = 2.00%) as QAPDA's cost (0027, correctly QAPDA's). Razorpay's own record,
after capture, carries the real `fee` and `tax` (GST at 18% on the fee). On the standard plan that is about 2.36%, more on
some cards and international cards, and 0% on some UPI. Example: ₹10,000 refill. Booked fee ₹200, Razorpay keeps about
₹236. Escrow in the books is then ₹36 higher than the bank, and reconciliation (0060/0061) will show the gap. Booking
`pay.fee` (and deciding whether GST on the fee is a cost or input credit) changes postings, so it is not done here. Q1.

#### R7: medium (go-live, no code). Test keys on production would make test cards "pay" real orders
On Razorpay test keys, anyone can pay with a test card, and the function would record it as real money. Decision 0041
keeps test keys on QA only, but nothing in code stops them reaching production. **Go-live checklist:** production function
secrets must be `rzp_live_…`. Better: at go-live, add a guard so production refuses a `rzp_test_` key. It could check
an environment name secret, for example. This is not added now so QA keeps working unchanged.

#### R8: info. Only the person who started the payment can pay it
A payment started by the server (bot, service role) has no `created_by`, so it cannot use Razorpay. A second cashier in
the same shop cannot finish a colleague's bill either. This is safe. It is noted in case a WhatsApp pay-link flow is
planned (that would need the webhook or a pay link, not this function).

### What the planned webhook must add (closed browser after paying)
1. Verify `X-Razorpay-Signature` as HMAC-SHA256 over the **raw** body with the **webhook secret**, which is a separate secret
   from the key secret. Do this before parsing. There is no user login and no `created_by` check.
2. Handle `payment.captured` and `order.paid`. Find the QAPDA payment by `gateway_order_id = payload.payment.entity.order_id`,
   and cross-check `notes.qapda_payment`. Apply the same amount and INR checks, then call `payments.capture_gateway`. That
   makes the webhook and the browser verify safe to run in any order. On an `authorized` event, capture only through the same path.
3. Remove duplicate events using `x-razorpay-event-id` (or rely on `capture_gateway`'s `'already'`). Answer 2xx quickly. Razorpay
   retries for 24 hours.
4. Do not mark a QAPDA payment `failed` on `payment.failed`. The customer can retry on the same order.
5. A sweep for `created` Razorpay payments older than about 15 minutes: fetch `/orders/{id}/payments` and record a captured one
   through `capture_gateway`. This covers missed webhooks.
6. Later: `refund.processed` / `refund.failed` to close `payments.unmatched` rows and real refunds.
7. Book the real fee (R6) if Param agrees.

### Questions for Param
- **Q1 (R6):** Should QAPDA's books use Razorpay's real fee per payment (and its GST) instead of a flat 2%?
- **Q2 (R1):** Money Razorpay took for a cancelled or already-paid payment is now listed for staff. Should it be refunded
  in full automatically (through the Razorpay API), or should staff decide each one, for example to match it to a new order?
  Who in QAPDA staff owns that list, and how fast?
- **Q3 (R7):** At go-live, may we add a hard guard so production refuses Razorpay test keys?

### What is on branch `review/money-pr2-0064` (from `f5be6e2`)
- `supabase/migrations/0065_money_review_0064_fixes.sql` (R1, R2). It is money code and needs its own fresh review (rule 8).
- `db/tests/checks_0065_review.sql`.
- `supabase/functions/razorpay/index.ts` (R1–R4).
- `core/payments/src/index.ts` (R5).
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0065 (fresh session, 28 Nov 2026)
Scope: commit `e1825fb`. That covers `supabase/migrations/0065_money_review_0064_fixes.sql` (`payments.capture_gateway` and
`payments.unmatched`), `db/tests/checks_0065_review.sql`, and the changes to `supabase/functions/razorpay/index.ts` and
`core/payments/src/index.ts`. I read them against decisions 0041 and 0027, `specs/payments/SPEC.md`, the R1–R8 findings
above, `payments.capture` (`0035:11`), `payments.void_if_open` (`0020:240`), every caller of `void_if_open`, and the five
owner handlers (`pos.payment_captured`, `orders.refill_paid`, `settle.due_paid`, `b2c.order_paid`, `engage.recharge_paid`).
`pnpm install`, `pnpm test` (139 passed), `pnpm db:test` (all checks passed, before and after the fixes) and `pnpm typecheck`
were run locally. I also ran a two-session race test on a throwaway local Postgres. The qapda-qa database was not touched,
and Razorpay was not called. The Deno function could not be type-checked, because there is no Deno here.

**Verdict: Not OK to merge** (`e1825fb` as it is). R1 is not fully closed. Under a cancel at the same moment, a customer's
money can still be taken by Razorpay and then recorded nowhere (S1, proven below). Migration 0066 and the function edit on
`review/money-pr2-0065` fix it. With them, it is **OK to merge once 0066 has its own fresh review** (rule 8). Before Razorpay
is used beyond QA, S5 also needs an Admin screen, and Param still has to answer Q1–Q3.

### What holds in 0065 (no change needed)
| Check | Result |
|---|---|
| Nothing paid without real money | `capture_gateway` is reached only after the signature check, and only after Razorpay's own record shows `captured`, the same order, the same amount and INR. It is `service_role` only (proven). Apps and the public cannot call it. |
| No double posting | The payment row is locked. The same Razorpay payment again answers `'already'`. A different Razorpay payment on a paid order goes to `unmatched` and posts nothing. The ledger idempotency keys still stop any repeat (proven in `checks_0065_review.sql`). |
| Closed payment | A `failed` (voided) payment is never revived. The money is listed with the reason. The function does not capture an `authorized` payment once the QAPDA payment is closed. |
| R2 retry | A retried verify now answers 200 ("paid"), not 409. The cashier is not pushed to take the money twice. |
| R3, R4 | Razorpay's record is read back after capture. Inputs are checked as strings with strict formats before use. Both are correct. |
| `payments.unmatched` | It has `org_id` (FK to organisations) and RLS is on. The select policy is `identity.is_qapda_staff()` only. `public`, `anon` and `authenticated` have no insert, update or delete, and `service_role` writes. One row per Razorpay payment (unique). Amount is `bigint` paise with `> 0`. It is not a ledger table, so append-only is not affected. Nothing is posted for unmatched money. |
| Money | Integer paise throughout. 0065 posts no journal entry of its own. |
| Feature switch | Unchanged: Razorpay is used only when `payment_gateway.mode = 'razorpay'`. |

### Findings
#### S1: high (fixed on branch). A cancel at the same moment deadlocks, and when capture loses, the money is lost
`capture_gateway` locks the **payment** row first. Then `payments.capture` calls the owner, which locks **its own** row
(bill, refill, due, b2c order or recharge). Every cancel path locks the other way round: `b2c.cancel` (`0035:37`),
`orders.cancel_my_order` (`0020:262`), `settle.pay_due` (`0048:16`) and `settle.void_statement` (`0044:80`) lock the owner
row, then call `payments.void_if_open`. If the two overlap, Postgres detects a deadlock and aborts one of them.
- If **capture** is aborted, its whole call rolls back, including any `unmatched` row. The function returns 409
  "deadlock detected". The cancel then commits and voids the payment. Razorpay has the money, the payment is `failed`, and
  nothing is listed. This is exactly the R1 loss.
- Reproduced on a local test database with two sessions (cancel-style lock order against `capture_gateway`). The capture
  side got `ERROR: deadlock detected`. Afterwards the payment was `failed`, `gateway_payment_id` was empty, and there were
  0 `unmatched` rows.
- The same loss happens for any other error raised while recording. For example, an owner refuses the money ("Recharge
  not found for this payment") and the whole call rolls back with nothing listed.

**Fix (0066 + function):**
- A lock clash (deadlock, serialisation failure, lock timeout, cancel) is passed back unchanged. The function retries the
  whole call up to 3 more times. Once the cancel has committed, the retry finds the payment closed and lists the money.
- Any other recording error is caught in a sub-transaction. The owner's half-done work is rolled back, the money is listed
  as "Paid but could not be recorded: …", and nothing is posted.
- A Razorpay payment that is already listed is never recorded later by a retry. It stays with staff, so it cannot be
  refunded and recorded both (Q2).
- I re-ran the race against 0066. When capture loses, the retry answers `unmatched`, the payment is `failed`, and there is 1
  row for staff. When cancel loses, the capture is `captured` and there are 0 rows. The cancel errors and can be retried;
  `b2c.cancel` then refunds as before.
- `checks_0066_review.sql` proves the following. A refused payment is listed once with its reason and is not marked paid.
  Nothing is posted for it. A retry stays listed and does not record the money.

#### S2: low (fixed on branch). The database's amount check compared QAPDA's amount with itself
The function passed `p.amount_paise` (QAPDA's own number) to `capture_gateway`, so the check `p.amount_paise <> amount`
could never fail. The function's own check against Razorpay held, so this was not exploitable. **Fix:** the function now
passes Razorpay's `pay.amount`, so the database check is a real second check.

#### S3: low (fixed on branch). The checks were not null-safe
`p.gateway_order_id <> null` is not true, so a missing order id or amount passed the check. A missing Razorpay payment id
also passed the format check (`null !~ …`). Only the server can call this function, and it always sends values. **Fix:**
missing inputs are refused, and the comparisons use `is distinct from` (proven).

#### S4: low (open, no change). A cancel that loses the clash shows an error
When the cancel side is the one aborted, the shop or customer sees a database error on "Cancel". Trying again works: the
order is then paid, and `b2c.cancel` refunds it as before. A cleaner fix is a single lock order for all owners, which is a
cross-module change. It is left for the webhook work.

#### S5: medium (open, before Razorpay goes beyond QA). Nobody can see the unmatched list yet
Rows are written and staff may read them, but no Admin screen shows `payments.unmatched`, and there is no way to mark a row
resolved: `resolved_*` can be written only by the service role. Until a screen exists, "listed for staff" means a staff
member has to run a query. This needs Q2's answer (refund or match, and who owns the list). It is not a code fix here.

#### S6: info. A payment can still go unrecorded if all retries fail
If all 4 attempts hit a lock clash, or the function crashes after Razorpay captured the money, the customer is told "do not
pay again; ask QAPDA to check this payment", but nothing is listed. Only the planned webhook and sweep (items 2 and 5 above)
close this. They should be in place before live keys.

### Questions for Param
None new. Q1–Q3 above still stand. S5 depends on Q2.

### What is on branch `review/money-pr2-0065` (from `e1825fb`)
- `supabase/migrations/0066_money_review_0065_fixes.sql` (S1, S3). This is money code and needs its own fresh review (rule 8).
- `db/tests/checks_0066_review.sql` (S1, S3; it also proves QAPDA staff can read the unmatched list).
- `supabase/functions/razorpay/index.ts` (S1 retry, S2).
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0066 (fresh session, 28 Nov 2026)
Scope: commit `e076962`. That covers `supabase/migrations/0066_money_review_0065_fixes.sql`, `db/tests/checks_0066_review.sql`
and the changes to `supabase/functions/razorpay/index.ts`. I read them against decision 0041, `specs/payments/SPEC.md`, the
reviews of 0064 and 0065 above, `payments.capture` (`0035:11`), `payments.void_if_open` (`0020:240`), the four cancel paths
(`b2c.cancel` `0035:37`, `orders.cancel_my_order` `0020:259`, `settle.pay_due` `0048:12`, `settle.void_statement` `0044:76`),
the five owner handlers, and every `test_decide`. `pnpm install`, `pnpm test` (139 passed) and `pnpm db:test` (all checks
passed) were run before and after my edits. I also ran two-session races on a throwaway local Postgres. The qapda-qa
database was not touched, and Razorpay was not called. The Deno function could not be type-checked, because there is no
Deno here.

**Verdict: OK to merge.** 0066 fixes S1–S3 correctly and completely in the database. I found two gaps in the server
function (T1, T2). They are about what the customer is told when recording fails, and they never post money. Both are fixed
on `review/money-pr2-0066` by function edits only, and they should be merged with 0066. No migration 0067 is needed:
0066 needs no change. Q1–Q3 are still with Param, and S5 (an Admin screen for the unmatched list) and S6 (webhook and sweep)
are still open before live keys.

### Every interleaving of verify with a cancel
Lock order: verify takes the payment row, then the owner row. Every cancel path takes the owner row, then the payment row
(`void_if_open`).

| Order | What happens | Money |
|---|---|---|
| Verify commits, then cancel | The cancel waits on the owner row, then re-reads it after the wait. `b2c.cancel` sees `paid_at` and refunds. `cancel_my_order` cancels a paid refill and gives the money back to the balance (`refill_part_cancelled`). `pay_due` and `void_statement` find the due `collected` and refuse. | Recorded once. The cancel refunds it as before. |
| Cancel commits, then verify | The payment is `failed`. `capture_gateway` lists it ("Paid after the payment was closed"). | Listed once, nothing posted. |
| Overlap, capture is aborted (deadlock) | The whole call rolls back and the 40P01 error is passed back. The function retries, finds the payment `failed`, and lists it. | Listed once. **Reproduced:** `failed`, 1 row, 0 entries. |
| Overlap, cancel is aborted | Capture records the money. The cancel errors, and trying again behaves as in the first row (S4). | Recorded once. **Reproduced:** `captured`, 0 rows, 2 entries (recharge + fee). |
| Owner refuses the money (any non-lock error) | The sub-transaction rolls back the owner's half-done work and the money is listed with the reason. The payment stays `created`. | Listed once, nothing posted (proven in `checks_0066_review.sql`). |
| Two verifies at once (same Razorpay payment) | They queue on the payment row. The second sees `captured` with the same id and gets `'already'`, or sees the listing and does nothing more. | Recorded once, or listed once. |
| `recover_due` (does not void) racing a due payment | There is no deadlock. `due_paid` credits the shop even on a recovered due, and the excess becomes a payout. This is not new. | Recorded once. |

**A retry cannot record money that is already listed.** `capture_gateway` records only if the payment is `created` and the
Razorpay payment id is not already in `payments.unmatched`. Both checks are made under the payment row lock. In Postgres's
default isolation (each new statement sees what other sessions have already saved), a retry waiting on the lock sees a
listing saved before it. Money that is recorded cannot also be listed: the `'already'` answer returns before the insert.
The payment status allows only `created`, `captured` and `failed`, so no later status can push recorded money into the list.
Mock `test_decide` refuses any payment whose `gateway` is not `mock`, so a Razorpay payment can be recorded only through
`capture_gateway`.

### What holds (no change needed)
| Check | Result |
|---|---|
| Error handling | Only lock clashes and cancels (`deadlock_detected`, `serialization_failure`, `lock_not_available`, `query_canceled`) are passed back. Each one rolls back the whole call, so nothing is half-written, and the retry starts clean. `when others` catches the rest. In PL/pgSQL, `others` never catches a cancel, so listing `query_canceled` is only explicit. A bug in posting (for example an entry that does not balance) is also caught: the money is listed with the error text and is not lost. Staff see the reason. Errors raised before the lock (bad id, mismatch, not found) refuse the call. The function already checks the same things against Razorpay, so in practice they cannot happen after money is taken. |
| S2 | The function now sends Razorpay's `pay.amount` (an integer number of paise, already checked against the payment). The database's check is now a real second check. |
| S3 | Missing inputs are refused, and the checks use `is distinct from` (proven). |
| Grants and RLS | Unchanged from 0065. `capture_gateway` is `security definer` with `search_path = ''`. It is revoked from `public`, `anon` and `authenticated`, and granted to `service_role` only. Only QAPDA staff can read `payments.unmatched` (proven in 0066), and apps cannot write to it. |
| Ledger | 0066 posts no entry of its own. Posting is still done only by `payments.capture` and the owners, with idempotency keys. No update or delete of journal entries. |
| Money | Integer paise (`bigint`) throughout. |

### Findings
#### T1: low (fixed on branch). A statement timeout is passed back for a retry, but the function did not retry it
0066 re-raises `query_canceled` (57014: a statement timeout or an admin cancel) so the call can be retried. The function
retried only 40P01, 40001 and 55P03. On 57014 it answered a raw 409 ("canceling statement due to statement timeout"). Razorpay
had the money and nothing was listed. If a cancel then committed, the money was recorded nowhere: the R1 loss again. This
can happen only if a statement timeout applies to the server's database role, or a capture waits on a locked owner row for
longer than that timeout. **Fix:** 57014 is added to the retried codes.

#### T2: low-medium (fixed on branch). After Razorpay may hold the money, some failures still told the customer "failed"
The app shows any error from verify as a failed payment, so the customer may pay again. Three paths did this:
- Any non-lock error from the database call (a network error, a PostgREST error, a timeout) answered 409 with the raw
  message, and nothing was listed.
- If reading Razorpay's record failed after the capture call, the answer was 402 "Payment is not complete", although the
  capture may have gone through.
- If the first read of Razorpay's record failed (Razorpay usually captures automatically), the answer was 400 "Payment
  does not match the order". A network error thrown by `fetch` became a 500.

**Fix:** each of these now answers 503 with "Your payment reached Razorpay but QAPDA could not record it yet. Do not pay
again; ask QAPDA to check this payment." Calls to Razorpay no longer throw. The money is still not listed on these paths,
because the database could not be reached. Only the planned webhook and sweep (S6, items 2 and 5 under "What the planned
webhook must add") close that. They must be in place before live keys.

#### T3: info. Money listed after an owner error leaves the payment open
When an owner refuses the money, the payment stays `created`, and the customer is told "already closed or paid … do not
pay again". A later different Razorpay payment on the same order would try to record again, and would be listed again if
the owner still refuses. This is safe (listed, never lost), and the reply text is good enough until S5 and Q2 are settled.

#### T4: info. The race is not in the automatic checks
The two-session race needs two connections and a test-only delay to make capture lose. It was run by hand here, as it was
in the review of 0065. A repeatable race script in `db/tests` would be worth adding with the webhook work.

### Questions for Param
None new. Q1–Q3 still stand. S5 depends on Q2.

### What is on branch `review/money-pr2-0066` (from `e076962`)
- `supabase/functions/razorpay/index.ts` (T1, T2: replies and retries only; posts nothing, changes no table).
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report.
- No migration: 0066 needs no change. No PR was opened. Nothing was approved or merged, and nothing was pushed to
  `claude/keen-tesla-679xam`.

## Review of 0067–0068 + Razorpay webhook/sweep (fresh session, 28 Nov 2026)
Scope: commit `246473d` on `claude/keen-tesla-679xam`. That covers `supabase/migrations/0067_razorpay_fee_refunds.sql`,
`0068_razorpay_sweep_timeout.sql`, `db/tests/checks_0067.sql`, the rewritten `supabase/functions/razorpay/index.ts`
(`settle()`, webhook, sweep, `sendRefund`, keys guard; deployed with verify_jwt off) and the Admin reconciliation page. I read
them against decisions 0027, 0041 and 0042, `specs/payments/SPEC.md` and the reviews of 0064–0066 above. I compared
`capture_with_fee` with `payments.capture` (`0035:11`), the 6-argument `capture_gateway` with 0066's, `b2c.cancel` with `0035:37`
and `b2c.refund_lines` with `0025:60` (no later redefinitions exist). I also grepped every b2c and POS refund path.
`pnpm install`, `pnpm test` (139 passed), `pnpm db:test` (all checks passed, before and after my fixes) and `pnpm typecheck` were run.
The function was type-checked with `deno check` (Deno 2.1.4 from npm), with a local stub for the esm.sh import. The qapda-qa
database was not touched, and Razorpay was not called.

**Verdict: Not OK to merge** (`246473d` as it is). Nothing in it can post money without real money, or refund more than
Razorpay holds. But three gaps go against decision 0042 as written:
- a missing Razorpay fee is booked as ₹0 (U1);
- the sweep can miss a paid payment for up to 3 days (U2);
- a customer refund that fails is shown to nobody (U3).

All three are fixed on `review/money-pr2-0067` (migration 0069, function and Admin edits, with checks). With them it is
**OK to merge once 0069 has its own fresh review** (rule 8). U8 is open before live keys.

### What holds (no change needed)
| Check | Result |
|---|---|
| `capture_with_fee` = 0035's `capture` + fee | Same lock, same `captured` → return and `created`-only rule, same five owner calls and the same `gw-fee:` entry for refill/due/wallet. The only changes: the fee is passed in (and refused if negative or ≥ the amount), and the GST part is stored only when 0 ≤ tax ≤ fee. `payments.capture` = `capture_with_fee(fee_for(amount, null))`, which gives the same fee as before. |
| `fee_for` | Razorpay's fee is used when 0 ≤ fee < amount (0 is real on some UPI). Otherwise the configured `fee_bps` applies, with the same rounding as 0035. The fee includes GST, and `gateway_tax_paise` keeps the GST part apart (0042 §1). |
| 6-argument `capture_gateway` | It is identical to 0066 apart from the fee, the tax and the reason text. The 4-argument form forwards with null fee and tax. Both are `service_role` only (proven). |
| `b2c.cancel` / `b2c.refund_lines` | Line for line, they are as 0035 and 0025, plus `request_refund` after the same ledger reversal, in the same transaction and under the same key (`b2c-refund:`, `b2c-door:`, `b2c-return:`). `refund_lines` only adds `returning payment_id`. Grants are unchanged (`create or replace` keeps them, and refund_lines is still revoked). |
| Every customer refund QAPDA books | Every `collections_pending`-debit reversal goes through `b2c.cancel` (customer, shop, staff, decline and no-shop routing all call it) or `refund_lines` (door returns in `deliver` 0025/0027, customer return 0025:185). The other `collections_pending` debits are `settle_due` payouts to the shop. POS returns (`pos.return_pieces` / `return_lines`) post no money: the shop settles at the counter. Refill/due money back to a shop stays on its balance (0042 §2). No path is missed. Every b2c order is paid online at `place_order`, so `paid_at` set means the payment is `captured`, and `request_refund` cannot block a cancel or delivery. |
| Unmatched money refunded once | The trigger fires only on a real insert (`on conflict do nothing` on `gateway_payment_id`), and `source_key = 'unmatched:<id>'` is unique. Only Razorpay-`captured` money is ever listed (`settle` stops at `released` / `pending` otherwise). The fee Razorpay kept is booked once, on `processed` only, under `gw-fee-unmatched:<id>`. |
| Refund state machine | `refunds_to_send` claims rows in one statement (`for update skip locked`, then `sending`), so two sweeps never take the same row. A row is only re-claimed after 10 minutes in `sending`, which is longer than an Edge Function can run. Every send first lists the Razorpay payment's refunds and matches `notes.qapda_refund`, so a send that timed out or crashed is recorded, never repeated. `processed` is final. A different Razorpay refund id for the same row is refused. Webhook and sweep answers in any order converge on Razorpay's status (proven for repeats and a late `failed`). Razorpay itself refuses to refund more than is left on a payment. |
| Webhook | The HMAC-SHA256 of the **raw** body with `RAZORPAY_WEBHOOK_SECRET` is checked in constant time before parsing. Only ids are taken from the payload: `settle` re-reads the payment from Razorpay and checks order, amount and INR. A replay changes nothing (`already`, `on conflict do nothing`, `processed` final). An order that is not QAPDA's (no `gateway_order_id` match, or not a `razorpay` payment) is ignored with a 200. A refund without our `notes.qapda_refund` uuid is ignored. |
| Sweep auth | The `x-qapda-sweep` header is compared with `QAPDA_SWEEP_SECRET` in constant time, and an empty secret refuses. The secret lives in Vault and in function secrets, never in the cron command text. |
| Routes without login | The webhook and sweep branches return before the login code. Every other request needs `auth.getUser` and `created_by`. No signed webhook or sweep can reach `order` / `verify`. |
| `payments.refunds` | It has `org_id` and RLS on. Select is for QAPDA staff or the payment's own org (proven: a shop does not see a brand's refunds). `public`, `anon` and `authenticated` have no writes, and `service_role` writes. Every new function is `security definer`, `search_path = ''`, and revoked from `public`, `anon` and `authenticated`. |
| Ledger | Append-only: no update or delete of journal rows. Both new entries balance (gateway_fees Dr / escrow_cash Cr) and are idempotent by key. Money is in integer paise throughout (`bigint`; the function passes Razorpay's integer paise). |
| Q3 keys guard | `QAPDA_ENV=production` refuses anything but `rzp_live_`, and any other project refuses `rzp_live_`. This runs before every route, the webhook and sweep included (Razorpay retries a refused webhook). |
| Lock order | `request_refund` locks the payment row after the owner row, the same order as `void_if_open`, so it adds no new deadlock (S4 is unchanged). |

### Findings
#### U1: medium (fixed, function). A missing Razorpay fee was booked as ₹0
`Number.isInteger(Number(pay.fee))` treats `null` and `""` as 0 (`Number(null) === 0`). If Razorpay's record has no fee,
`capture_gateway` receives fee 0, `fee_for` accepts 0 as real, and QAPDA books no fee while Razorpay keeps about 2.36%. The
configured fall-back promised in 0042 §1 never applied. On unmatched money, `fee_paise` became 0, so its refund booked no fee
either. **Fix:** only a JSON integer ≥ 0 counts. Anything else is sent as null, and the configured rate applies. Tax is handled
the same way.

#### U2: medium (fixed, 0069). The sweep could miss a paid payment for 3 days
`open_gateway_payments` returned the **50 oldest** `created` Razorpay payments of the last 3 days. Every abandoned checkout
(Razorpay opened, then closed) stays `created` for 3 days. Once 50 of them exist, a customer who paid and closed the browser
is not looked at until the older ones age out. That is the case the sweep exists for (S6). **Fix:** a new column,
`payments.payments.gateway_checked_at`. The query marks what it returns and orders by "never checked, then checked longest
ago". Proven with 60 older abandoned checkouts: a payment never asked about is checked first, and the next run moves on.

#### U3: medium (fixed, Admin). A customer refund that fails was shown to nobody
Admin → Reconciliation listed only `payments.unmatched`. A customer refund (cancel, door, return) that Razorpay refused 5
times, or that Razorpay created and then failed, stayed `failed` in `payments.refunds`, and no screen showed it. The
customer's money would then not go back, and nobody would know. Decision 0042 §2 says "Staff see every case in Admin →
Reconciliation". **Fix:** a card on that page lists every refund not yet `processed`, with its status, attempts, error and
Razorpay id. Staff already have RLS read access. No money changes.

#### U4: low (fixed, 0069). A refund Razorpay itself failed was "retried" pointlessly
After `refund.failed`, the row is `failed` with a Razorpay refund id. Every 30 minutes `refunds_to_send` re-claimed it, the
lookup found the same failed refund, and it recorded `failed` again, 5 times. This was safe (it can never send twice) but
noisy, and it looked as if it was being retried. **Fix:** only a refusal (no Razorpay refund id) is retried. A refund that
Razorpay created and then failed stays for staff (U3). Proven.

#### U5: low (fixed, 0069). The cap left out failed refunds that are retried later
`request_refund` summed refunds `status <> 'failed'`, but a failed one is re-sent later. Today's callers cannot ask twice for
the same money, and Razorpay refuses over-refunds, so no money was at risk. But the database promise that refunds never
exceed the payment did not hold on its own. **Fix:** every refund of the payment counts, except unmatched ones (a different
Razorpay payment). Proven.

#### U6: low (fixed, 0069). Unmatched money listed before 0067
Rows written by 0065/0066 (QA) got no refund, because the trigger fires only on insert, and they have no `fee_paise`. **Fix:**
- every unresolved unmatched row is queued for its full refund (Q2). If staff already refunded one by hand from the
  dashboard, as the old page told them to, Razorpay refuses it, and it shows as `failed` (U3), never paid twice;
- on `processed`, a missing fee is booked at the configured rate (0042 §1).

Proven.

#### U7: low (fixed, function). Follow-up of sent refunds always took the same 20
The sweep asked Razorpay about the 20 `sent` refunds with the oldest `updated_at`, and a still-pending answer did not touch
the row. Normal-speed refunds take days, so with more than 20 pending, newer ones were never followed up (only the webhook
would close them). **Fix:** a still-pending refund is re-recorded as `sent`, which moves it to the back of the queue.

#### U8: medium (open, before live keys). The sweep only recovers payments that are still open
The sweep asks about QAPDA payments still `created`, and records one Razorpay payment per order. Two cases depend on the
webhook alone:
- money paid after the payment was closed (cancelled order);
- a second payment on the same order.

If the webhook is not set up, or Razorpay gives up after its 24 hours of retries, that money is never listed and never
refunded. **Before live keys:** confirm the webhook is active on the live account, with the events payment.captured,
payment.authorized, order.paid, refund.processed and refund.failed. Have the named staff member check Razorpay's webhook
delivery log weekly, or add a daily sweep of `failed` Razorpay payments from the last day. That is not done here, because it
multiplies Razorpay calls.

### Questions for Param
- Decision 0042 §2 still needs the **name of the staff member** who watches Admin → Reconciliation. It now shows both lists:
  unmatched money, and refunds not yet confirmed.

### What is on branch `review/money-pr2-0067` (from `246473d`)
- `supabase/migrations/0069_money_review_0067_fixes.sql` (U2, U4, U5, U6). This is money code and needs its own fresh
  review (rule 8).
- `db/tests/checks_0069_review.sql`.
- `supabase/functions/razorpay/index.ts` (U1, U7). It must be redeployed with verify_jwt off.
- `apps/admin/app/reconciliation/page.tsx` (U3).
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0069–0070 (fresh session, 28 Nov 2026)
Scope: commit `7c7dbda` on `claude/keen-tesla-679xam`. That covers `supabase/migrations/0069_money_review_0067_fixes.sql`
(U2, U4, U5, U6), `0070_razorpay_sweep_closed.sql` (U8), `db/tests/checks_0069_review.sql`, the function changes since
`246473d` in `supabase/functions/razorpay/index.ts` (U1, U7, U8) and the Admin reconciliation page (U3). I read them
against CLAUDE.md, decision 0042, `specs/payments/SPEC.md` and the review of 0067–0068 above, and compared every
redefined function with its 0067 version. `pnpm install`, `pnpm test` (139 passed), `pnpm db:test` (all checks passed,
before and after my fixes) and `pnpm typecheck` were run. The function was type-checked with `deno check` (Deno 2.1.4,
with a local stub for the esm.sh import). The qapda-qa database was not touched, and Razorpay was not called.

**Verdict: Not OK to merge** (`7c7dbda` as it is). Each of U1–U7 is correct, and nothing in 0069–0070 can refund money
twice, or refund money that belongs to an open or captured payment. But U8 is not complete. A second payment on a paid
order was watched for only 2 hours, and it could be passed over for all of that time (V1). Under load, the sweep could
run out of time before sending refunds (V2). With the fixes on `review/money-pr2-0069` (migration 0071, function and
Admin edits, with checks), it is **OK to merge once 0071 has its own fresh review** (rule 8).

### What holds (no change needed)
| Check | Result |
|---|---|
| U1 (function) | `whole()` accepts only a JSON integer ≥ 0. `null`, `""`, a missing value or a negative are all sent as null, so `fee_for` uses the configured rate. The unmatched row then gets `fee_paise` null, and U6 books the configured rate. Correct and complete. |
| U2 rotation | `open_gateway_payments` marks what it returns and orders by "never asked, then asked longest ago". Every open payment of the last 3 days is reached within (count ÷ 50) runs. It is `volatile` plpgsql, and supabase-js `rpc` uses POST, so it runs read-write. |
| U2/U8 locking | Both claim queries lock with `for update skip locked` inside one statement, so a sweep never waits on a payment row that a cancel or capture holds. The outer update touches only rows its own subquery locked, so it adds no deadlock. Two sweeps at once: the second takes different rows, or the same ones again (open list, under 50 rows). That is harmless: `capture_gateway` locks the payment and answers `already`, and a second capture POST to Razorpay fails without effect. The closed list also skips anything asked about in the last 10 minutes. `payments.payments` has no triggers, so setting `gateway_checked_at` has no side effects. |
| U4 | Only a refusal (no Razorpay refund id) is re-claimed, at most 5 times. A refund Razorpay created and then failed stays `failed`, and staff see it (U3). A row stuck in `sending` is still looked up at Razorpay before any resend. |
| U5 cannot block a legitimate refund | The callers are `b2c.cancel` (the whole `total_paise`, which equals the payment, `0023:39/51`, before delivery only) and `refund_lines` (distinct lines, at or after delivery). Their legitimate sum can never exceed the payment, so counting failed rows never blocks one. A refusal is retried on the same row, not on a new one. Unmatched refunds (a different Razorpay payment) are left out. |
| U6 cannot refund twice | The back-fill covers only unresolved rows, and only once per row (`source_key 'unmatched:<id>'` unique, `on conflict do nothing`, the same key as the trigger). No staff function ever resolved or captured an unmatched row. `capture_gateway` never captures a Razorpay payment that is listed as unmatched. If staff refunded one by hand, Razorpay refuses a full refund of money that is already refunded (see V6). The fee fall-back is booked once, under `gw-fee-unmatched:<id>`, on the first `processed` only. |
| U7 | The touch moves a still-pending refund to the back of the follow-up queue. `processed` stays final. (A race with `refund.failed`: see V4.) |
| U3 | Staff can read `payments.refunds` (RLS: QAPDA staff or the payment's own org). No money changes. (Hidden rows: see V5.) |
| U8, closed or second money: listed and refunded exactly once | Sweep, webhook and browser verify all go through `settle`, then `capture_gateway`. That function locks the QAPDA payment row. A `failed` or `captured` row never goes back to `created`. Money on a closed order, or a captured payment other than the recorded one, is inserted into `payments.unmatched` once (`gateway_payment_id` unique, `on conflict do nothing`). The trigger then queues exactly one full refund (`source_key` unique), and the refund goes to that Razorpay payment. In any order and any number of repeats, the outcome is one row and one refund. |
| U8, never refunds money that belongs to a payment | The recorded Razorpay payment is skipped (`x.id === p.gateway_payment_id`; a captured row always has it set). Only Razorpay-`captured` money is ever listed. An `authorized` payment on a closed or paid order is never captured by QAPDA (`released`, or skipped), so QAPDA never takes a second payment itself. `gateway_order_id` is unique, so a Razorpay order belongs to exactly one QAPDA payment. |
| Grants | Every new or redefined function is `security definer`, `search_path = ''`, revoked from `public`, `anon` and `authenticated`, and granted to `service_role`. This is proven for both sweep lists. |
| Ledger and paise | Neither migration writes journal rows except through `ledger.post_entry`. The only entry is the fee one (gateway_fees Dr / escrow_cash Cr, the same amount), and it is idempotent by key. There are no updates or deletes of ledger rows. Every amount is `bigint` paise, and the function passes Razorpay's integer paise. |

### Findings
#### V1: medium (fixed, 0071). A second payment on a paid order could be passed over
`closed_gateway_payments` sorted only by "asked about longest ago". Closed payments are asked about again every rotation
for 3 days, and every cancelled checkout counts as one. With about 240 or more of them, the rotation takes over 2 hours.
Now take a payment that sat open for more than 15 minutes, so the open sweep had already asked about it. It was then
paid, and it sorted behind all of those closed payments. Its 2-hour window ended before it was asked about. Also, a
second payment that Razorpay captures more than 2 hours later (a late bank authorisation with auto-capture) was never
looked for. In both cases the money relied on the webhook alone, which is the gap U8 set out to close.
**Fix (0071):**
- a payment not asked about since it was closed or paid comes first;
- captured payments are watched for 3 days, like closed ones.

The number of calls stays at 30 or fewer per run. Proven: a payment paid since its last check is picked ahead of 40
closed payments, and one captured a day ago is still watched.

#### V2: medium (fixed, function). Under load the sweep could run out of time before refunds
One run makes these Razorpay calls, one after another:
- up to 50 order look-ups, plus 1–3 calls for each paid order;
- up to 30 look-ups of closed orders;
- up to 40 calls to send refunds;
- up to 20 refund follow-ups.

That is about 90–130 calls on a normal run, and about 240 at worst. Refunds came last. A slow Razorpay or a busy run
could reach the Edge Function's time limit (about 150 s with no reply). Refunds would then wait run after run, and that
is the money going back to customers. **Fix:** each run sends refunds first, then follows up sent ones, then checks open
and closed payments. It starts no new Razorpay call after 100 s. Work it does not reach is safe: a claimed refund is
looked up at Razorpay before any resend, and a payment is simply asked about on a later run. Call volume is unchanged.

#### V3: low (fixed, function). Only the first captured payment on an open order was tried
The open sweep settled only `items.find(captured)`. Suppose an order has a payment that is already listed (an owner
refused to record it, and the payment stays open), and the customer then pays again. If Razorpay listed the old payment
first, every sweep picked it again ('unmatched', no change). The new money was then neither recorded nor refunded
without the webhook. **Fix:** every captured payment on an open order is settled. The first is recorded; any other is
listed and refunded. An authorised payment is still captured only when none was captured.

#### V4: low (fixed, 0071). A failed refund could be turned back to `sent`
The U7 touch can land after a `refund.failed` webhook (Razorpay answered "pending" just before the refund failed). It then
rewrote the final `failed` as `sent` and cleared the error. The next follow-up would find `failed` again, so no money
moved, but for that time staff saw a wrong status. **Fix:** once a refund has failed at Razorpay, `sent` does not change
it. Proven.

#### V5: low (fixed, Admin). New failed refunds could be hidden
The card showed the 100 oldest refunds not yet `processed`. Failed refunds never leave that list (there is no way to
close one), and normal refunds stay `sent` for 5–7 days. Once there were 100 of them, a new failure was not shown, and the
badge stopped at 100. **Fix:** failed refunds are listed first, newest first, then the refunds in progress, oldest first.
Both have exact counts on the badge. No money changes.

#### V6: low (open, for Param or staff). Unmatched money refunded by hand before 0067
The U6 back-fill queues a refund for these rows. Razorpay refuses it (the money is already refunded), so it shows as
`failed` for good, and nothing records that it was handled. The fee Razorpay kept on those payments is never booked, so
`gateway_fees` is understated by that amount. No money is paid twice. This affects only rows written by 0065/0066, which
is QA data unless they also exist on production. A staff action to close a failed refund (and book the fee) is a new
feature, so it is not added here. Until then, staff can see these rows in Admin → Reconciliation.

### Still open
- Decision 0042 §2: the name of the staff member who watches Admin → Reconciliation.
- Before live keys: confirm the webhook is active on the live account (payment.captured, payment.authorized, order.paid,
  refund.processed, refund.failed). The sweep is now a full back-up for 3 days after each payment is opened, closed or paid.
  Money paid on a payment left open for more than 3 days still relies on the webhook.

### What is on branch `review/money-pr2-0069` (from `7c7dbda`)
- `supabase/migrations/0071_money_review_0069_fixes.sql` (V1, V4). This is money code and needs its own fresh review
  (rule 8).
- `db/tests/checks_0071_review.sql`.
- `supabase/functions/razorpay/index.ts` (V2, V3). It must be redeployed with verify_jwt off.
- `apps/admin/app/reconciliation/page.tsx` (V5).
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0071 (fresh session, 28 Nov 2026)
Scope: commit `5ba82cf` on `claude/keen-tesla-679xam`. That covers `supabase/migrations/0071_money_review_0069_fixes.sql`
(V1, V4), `db/tests/checks_0071_review.sql`, the function changes in `supabase/functions/razorpay/index.ts` (V2, V3) and
the Admin reconciliation page (V5). I read them against CLAUDE.md, decision 0042, `specs/payments/SPEC.md` and the review
of 0069–0070 above, and compared both redefined functions with their 0069/0070 versions. `pnpm install`, `pnpm test`
(139 passed), `pnpm db:test` (all checks passed, before and after my fixes) and `pnpm typecheck` were run. The function was
type-checked with the repo's TypeScript (strict, with a local stub for `Deno` and the esm.sh import; Deno itself was not
available here). The qapda-qa database was not touched, and Razorpay was not called. V6 is with Param and was not touched.

**Verdict: Not OK to merge** (`5ba82cf` as it is). V1–V5 are each correct, and nothing in 0071 can send a refund twice,
refund money that belongs to an open or captured payment, or write to the ledger outside `ledger.post_entry`. But the V2
time budget undoes the V1 fix in exactly the case it is for: under load, payments the run did not reach are stamped as
asked and lose their place (W1). With the fixes on `review/money-pr2-0071` (migration 0072, function edits, with checks),
it is **OK to merge once 0072 has its own fresh review** (rule 8).

### What holds (no change needed)
| Check | Result |
|---|---|
| V1 ordering | "Not asked since it closed or was paid" (`checked_at` null or older than `decided_at`) sorts first, then the rotation. Every path that closes or pays a payment sets `decided_at` (`0017:166/177`, `0020:233/242`, `0022:239`, `0023:424`, `capture_with_fee`), so the test is reliable. A payment the open sweep captures in the same run is held back by the 10-minute rule and comes first on the next run: one extra look-up, harmless. Captured payments are now watched for 3 days. |
| V1 never refunds a payment's own money | Unchanged from 0070: only Razorpay-`captured` payments other than the recorded `gateway_payment_id` are settled, through `capture_gateway`, which locks the payment and lists the money once (`gateway_payment_id` unique). A customer payment QAPDA refunded itself keeps `status = 'captured'` and its own id, so it is skipped. |
| V2 refunds first, budget | A refund claimed by `refunds_to_send` but deferred by the budget stays `sending`, is reclaimed after 10 minutes and is looked up at Razorpay (by `notes.qapda_refund`) before any POST, so it can never be half-recorded or sent twice. If the run is killed between the refund POST and `refund_result`, the same lookup applies. (It uses one of the 5 attempts that count only for refusals; acceptable.) |
| V3 every captured payment | The first captured payment `capture_gateway` sees is recorded; any other is listed in `payments.unmatched` once and refunded once. A payment already listed answers `unmatched` without a new row. A concurrent webhook for the other payment is serialised by the payment lock: one recorded, one refunded. An authorised payment is captured only when none was captured, so QAPDA never takes a second payment itself. |
| V4 | A refund that failed at Razorpay (`failed` with a Razorpay id) ignores a late `sent`. `processed` stays final. A refusal (no Razorpay id) is still retried by `refunds_to_send`, as before. |
| V5 | Failed refunds (newest first) and refunds in progress (oldest first) are read separately with exact counts; together they are every refund not `processed`. Read-only, RLS unchanged. |
| Rotation under concurrent sweeps | Both lists claim with `for update skip locked` in one statement; the closed list also skips anything stamped in the last 10 minutes, so two runs never take the same closed row. Two runs can take the same open rows; `capture_gateway` answers `already`. |
| Grants | `closed_gateway_payments` and `refund_result` stay `security definer`, `search_path = ''`, revoked from `public`, `anon`, `authenticated`, granted to `service_role`; proven in the checks. |
| Ledger and paise | 0071 writes no journal rows except the existing idempotent fee entry in `refund_result` (`gw-fee-unmatched:<id>`, gateway_fees Dr / escrow_cash Cr, same amount). No updates or deletes of ledger rows. Every amount is `bigint` paise. |

### Findings
#### W1: medium (fixed, 0072 and function). Under load, payments the run did not reach looked "asked"
`open_gateway_payments` and `closed_gateway_payments` stamp `gateway_checked_at = now()` on every row they hand out. When
the V2 budget stopped the run (the loop `break`s), the rest of the rows kept that stamp although Razorpay was never asked.
A payment just paid then counted as "asked since it was paid" and lost its place at the front of the closed list, which
is the V1 fix. It went to the back of a rotation that, under load, takes hours. An open payment likewise went to the back
of the open rotation. The budget is reached only under load, so this is exactly when V1 matters. The same happened when
Razorpay did not answer a closed-order look-up. **Fix:** the function hands back every row it did not ask about (and
closed rows Razorpay did not answer) through `payments.gateway_not_checked(ids)`. It sets only `gateway_checked_at` to
null, only on Razorpay payments stamped in the last 5 minutes, at most 200 ids, service role only. The rows then come first
on the next run. It moves no money and changes no status. Proven: a handed-back payment is claimed again at once; an old
stamp is not cleared; a user cannot call it.

#### W2: low (fixed, function). One slow Razorpay call could carry a run past its budget
The 100 s check runs only before each step, and Razorpay calls had no timeout. A step can make up to four calls (look-up,
capture, read-back, record), so one hanging call could run past pg_net's 120 s wait and the Edge Function's limit. Nothing
is lost (every step is idempotent), but the W1 hand-back would not run. **Fix:** every Razorpay call gives up after 15 s.
This is safe on every path: a refund POST that timed out stays `sending` and is looked up before any resend; a capture POST
is read back; a timed-out order creation leaves only an unused Razorpay order and an error for the payer, as a network
error did before.

#### W3: low (open, watch before volume grows). The closed list has a fixed capacity
The closed list takes at most 30 payments per run, 2,880 a day. Every Razorpay payment captured or closed in 3 days is in
it (online, refill, dues, wallet, POS UPI/card if on Razorpay). Above roughly 2,500 such payments a day, the "not asked
since paid" queue itself grows faster than it is worked, and the newest payments may not get their look before 3 days
pass; late or second money on them would then rely on the webhook. Nothing is refunded wrongly. Not fixed here: raising
the limit raises Razorpay call volume and should be sized with real traffic. Suggest checking the sweep's output counts
before production volume nears that level.

#### Still open (unchanged)
- V6 (with Param or staff): unmatched money refunded by hand before 0067.
- Decision 0042 §2: the name of the staff member who watches Admin → Reconciliation.
- Before live keys: confirm the live webhook (payment.captured, payment.authorized, order.paid, refund.processed,
  refund.failed).

### What is on branch `review/money-pr2-0071` (from `5ba82cf`)
- `supabase/migrations/0072_money_review_0071_fixes.sql` (W1). Money code: needs its own fresh review (rule 8).
- `db/tests/checks_0072_review.sql`.
- `supabase/functions/razorpay/index.ts` (W1, W2). It must be redeployed with verify_jwt off.
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of 0072 (fresh session, 28 Nov 2026)
Scope: commit `6562219` on `claude/keen-tesla-679xam`. That covers `supabase/migrations/0072_money_review_0071_fixes.sql`
(`payments.gateway_not_checked`), `db/tests/checks_0072_review.sql`, and the function changes in
`supabase/functions/razorpay/index.ts` (15-second Razorpay timeouts, W2; hand-back of unreached payments, W1). I read them
against CLAUDE.md, decision 0042, `specs/payments/SPEC.md` and the review of 0071 above. `pnpm install`, `pnpm test`
(139 passed), `pnpm db:test` (all checks passed, before and after my fix) and `pnpm typecheck` were run. The function was
type-checked (strict, local stub for `Deno` and the esm.sh import) and run with Razorpay and the database stubbed
(`specs/payments/tests/function-check-0072.mjs`). The qapda-qa database was not touched, and Razorpay was not called.

**Verdict: Not OK to merge** (`6562219` as it is). W1 and W2 are fixed correctly, and `gateway_not_checked` is safe. But
the W2 timeout makes a refund-resend path reachable (X1): a refund look-up whose answer is cut off reads as "no earlier
refund", and the refund is sent again. With the fix on `review/money-pr2-0072` (function only, no migration, with a
check), it is **OK to merge once the X1 fix has its own fresh review** (rule 8). It is a small function edit.

### What holds (no change needed)
| Check | Result |
|---|---|
| W1 fixed | Rows not reached before the budget (open and closed lists) and closed rows Razorpay did not answer are handed back and come first next run. Proven by `checks_0072_review.sql`; also by the function check (a closed look-up cut off is handed back, after X1). |
| `gateway_not_checked` only moves `gateway_checked_at` | One `update` that sets only `gateway_checked_at = null`, only for `gateway = 'razorpay'` rows stamped in the last 5 minutes, at most 200 ids (the two lists hand out 50 + 30). No trigger is on `payments.payments`, so nothing else fires. No status, amount, payment id or ledger row is touched. |
| Service role only | `security definer`, `search_path = ''`, revoked from `public`, `anon`, `authenticated`, granted to `service_role`; the check proves a logged-in user is refused. |
| Concurrent sweeps | The closed list skips rows stamped in the last 10 minutes, so another run cannot have asked about a row this run hands back. On the open list two runs can share rows; a hand-back then only causes one extra look-up next run. |
| W2: timed-out refund POST | `rzpJson` catches the abort and returns no answer: `sendRefund` returns `unknown`, the refund stays `sending`, is reclaimed after 10 minutes and is looked up by `notes.qapda_refund` before any POST. (See X1 for the look-up itself.) |
| W2: timed-out capture | The capture POST's error is swallowed and the payment is read back from Razorpay; it is recorded only if Razorpay says `captured` for this order and amount. A read-back that times out returns `unknown`; nothing is recorded. |
| W2: timed-out order creation | Throws, the payer gets an error, no order is attached; a Razorpay order may exist that nobody was given, so no money can arrive on it. Same as a network error before. |
| W2: webhook | A timeout inside `settle` gives `unknown`, the webhook answers 500 and Razorpay retries. |
| Ledger | 0072 posts no journal entry and changes no ledger row. The function changes call no new database function except `gateway_not_checked`. |

### Findings
#### X1: medium (fixed, function). A refund look-up cut off by the timeout led to the refund being sent again
`rzpJson` returned `ok: true` whenever Razorpay's headers came back, even when the body could not be read
(`r.json().catch(() => null)`). The 15 s timeout (W2) also covers reading the body, so a slow answer now often ends exactly
that way. `sendRefund` asks Razorpay for the payment's refunds before sending. If that list was cut off, it read as an
empty list, found no earlier refund and POSTed a new one. When the earlier POST had reached Razorpay (the very case the
look-up is for: a refund left `sending` after a timeout), the customer was refunded twice. Razorpay stops a second full
refund (it would exceed the payment), but a partial customer refund (part cancel, return) can be paid out twice. The same
gap applied to a non-JSON answer or one with no `items`. Before 0072 this needed a dropped connection mid-body; the
timeout makes it ordinary under load. **Fix:** an answer counts only with a readable JSON body, and `sendRefund` sends
only after a readable `items` list without the refund. Anything else leaves it `sending` for the next run. The fix also
hands back a closed-order look-up cut off the same way (W1). Proven by `specs/payments/tests/function-check-0072.mjs`: the
old code sends a second refund in all three cut-off cases; the fixed code sends none, still records an earlier refund it
finds, and still sends exactly once when the list is readable and empty.

#### X2: low (open). The refund look-up reads only Razorpay's first page
`/payments/{id}/refunds` returns 10 refunds by default. A payment with more than 10 refunds could have its earlier attempt
on a later page, and it would be sent again. Rare for one payment. Suggested fix: add `?count=100`. Not fixed (low).

#### X3: low (open). A long step can outlast the 5-minute hand-back window
`late()` is checked per payment, not per Razorpay payment inside it. A closed order with several captured payments makes up
to three 15 s calls for each. If the hand-back comes more than 5 minutes after a row was claimed, that row is not handed
back and only loses its place (W1 as before). The Edge Function's own limit makes this unlikely. Nothing is refunded
wrongly.

#### X4: info (open). An open-list look-up Razorpay did not answer is not handed back
Only closed rows are handed back on no answer (as W1 describes). An open payment goes to the back of the open rotation
(50 per run); the webhook and the payer's own verify still record it. Acceptable.

#### Still open (unchanged)
- W3 (closed list capacity), V6, decision 0042 §2 (staff member who watches Admin → Reconciliation), and the live webhook
  events before live keys.

### What is on branch `review/money-pr2-0072` (from `6562219`)
- `supabase/functions/razorpay/index.ts` (X1). Money code: needs its own fresh review (rule 8). It must be redeployed with
  verify_jwt off.
- `specs/payments/tests/function-check-0072.mjs` (check for X1).
- `specs/payments/SPEC.md` and `specs/payments/CHANGELOG.md`.
- This report. No new migration was needed.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.

## Review of the X1/X2 function fix (fresh session, 28 Nov 2026)
Scope: commits `8fbe726` (X1: `rzpJson` counts an answer only with a readable JSON body; `sendRefund` sends only after a
readable `items` list) and `9b8e010` (X2: the refund look-up reads `?count=100`) in `supabase/functions/razorpay/index.ts`,
and `specs/payments/tests/function-check-0072.mjs`. Read against CLAUDE.md, decision 0042 and the review of 0072 above
(X1–X4). Every caller of `rzpJson` was traced. `node specs/payments/tests/function-check-0072.mjs` (13 checks, all ok; the
pre-X1 code `6562219` fails 5 of them), `pnpm test` (139 passed) and `pnpm db:test` (all checks passed) were run. The
qapda-qa database was not touched and Razorpay was not called.

**Verdict: OK to merge** (`8fbe726` + `9b8e010`). No path found that sends a refund twice, records a payment wrongly or
loses money. No medium or high finding; no function change was needed. The function must be redeployed with verify_jwt
off (as before).

### What holds
| Check | Result |
|---|---|
| Razorpay refusing (HTTP error with JSON error body) | `ok` is false but `body` keeps the parsed error, so `sendRefund` still reaches `sent.body?.error` and records `failed` with Razorpay's description. Proven for 400 and 500 (new checks). A `failed` row with no Razorpay id is retried after 30 min (at most 5 times) and is looked up first, so a 500 where Razorpay did create the refund is found and recorded, not resent. |
| Refund POST with no readable answer | Cut off, a non-JSON error page (502), or a 200 with neither `id` nor `error`: returns `unknown`, records nothing, stays `sending`, reclaimed after 10 min and looked up before any resend (new checks). |
| Refund look-up | Sends only when the list is readable and holds an `items` array without this refund. A refused look-up (400 JSON) sends nothing (new check). An earlier refund found is recorded with its own status. |
| `fetchPay` (capture path, webhook, sweep) | A body that is not an object now returns `null` → `unknown`; before, `null` was returned as a payment and `settle` would have thrown on `pay.order_id`. Safer. An unreadable answer can never record a payment: `capture_gateway` runs only after Razorpay says `captured` for this order, amount and INR. |
| Refund status follow-up (`/refunds/{id}`) | Needs `ok` and a `status`; otherwise `unknown`, asked again next run. Unchanged in effect. |
| Order payment lists (open and closed) | Not readable → open: `unknown`, asked again; closed: handed back (W1), proven by the existing check. |
| `?count=100` | Razorpay's "fetch refunds for a payment" takes `count` (default 10, max 100). Read on the look-up only; the check proves the URL. |
| 15-second timeouts | Every timed-out call ends as "no answer": refund POST → `sending` → looked up; capture POST → swallowed and read back; order creation → error to the payer, no order attached; webhook → 500, Razorpay retries. The Edge Function being stopped mid-call ends the same way. None of these posts a journal entry. |
| Ledger | Nothing in these commits posts or changes a journal entry. |

### Findings
#### Y1: low (open). A look-up Razorpay keeps refusing leaves the refund `sending` for ever
If `/payments/{id}/refunds` answers with an error every time (for example the payment belongs to the other key set),
`sendRefund` returns `unknown` on every run: the refund is reclaimed every 10 minutes with `attempts` rising, but never
becomes `failed`, so it does not stand out in Admin → Reconciliation as a failure. No money moves. This existed before X1.
Suggested: after N `sending` attempts, record `failed` with the look-up's error (look-up only, never the POST).

#### Y2: info (open). `?count=100` should be seen working on test keys before live keys
If Razorpay ever rejected the parameter, every refund would stay `sending` (safe, but stuck; see Y1). Razorpay documents
it; confirm once on the test account with one real refund.

#### Y3: info (open). An open or closed order list that is readable but has no `items` reads as "no payments"
Open list: counted `not_paid`, asked again next rotation. Closed list: treated as answered and not handed back (like X4).
No money is recorded or refunded wrongly; the webhook and the payer's verify still record a payment. Acceptable.

#### Y4: info (open). Over 100 refunds on one payment
The look-up reads only the first 100. Not a realistic case for one payment.

#### Still open (unchanged)
- X3, X4, W3, V6, decision 0042 §2 (staff member who watches Admin → Reconciliation), and the live webhook events before
  live keys.

### What is on branch `review/money-pr2-x1` (from `7f756a0`)
- `specs/payments/tests/function-check-0072.mjs` (new checks: Razorpay refusal and no-answer cases for the refund POST,
  refused look-up, `?count=100`).
- `specs/payments/CHANGELOG.md` and this report. No function or migration change.
- No PR was opened. Nothing was approved or merged, and nothing was pushed to `claude/keen-tesla-679xam`.
