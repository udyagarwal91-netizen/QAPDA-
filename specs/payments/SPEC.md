# core/payments — specification

Money from customers comes only through the payment gateway (Razorpay; decision 0012). Database: migration 0017.

- `payments.payments`: one row per gateway payment — purpose (`pos_sale` now; `refill` next), the record it pays for,
  amount, UPI / card, gateway, order id, status created → captured or failed, gateway fee.
- `payments.start` (called by the owning module), `payments.capture` (gateway confirmed; repeated confirmations change
  nothing; hands over to the owner, e.g. `pos.payment_captured`), `payments.fail`.
- Gateway setting (`config.settings.payment_gateway`): `off` (cash only), `mock` (test stand-in, QA), `razorpay` (live);
  fee in basis points. Set by QAPDA staff in Admin → Payments; audited.
- Test stand-in: `payments.test_decide` lets the shop's screen play "paid" or "failed"; refused unless the mode is `mock`.
- To go live: Razorpay account (Param), keys stored as secrets on the server only, an Edge Function that creates the
  Razorpay order and receives the webhook (signature checked) and calls `payments.capture`. Apps never hold the secret.
- Purpose `wallet` (migration 0029): a brand's wallet recharge; on capture `engage.recharge_paid` posts `wallet_recharge`.
  The brand owner or accounts can play the test decision for their own recharge.

## Razorpay checkout (migration 0064, decision 0041)
- Edge Function `razorpay` (server only; holds `RAZORPAY_KEY_ID` / `RAZORPAY_KEY_SECRET` as function secrets, never in apps
  or git). Signed-in callers only.
  - `order`: only the person who started the payment, only a `razorpay` payment still `created`. Creates the Razorpay
    order for exactly the stored amount in INR and records it once (`payments.attach_order`, service role only).
  - `verify`: checks the Razorpay signature (HMAC-SHA256 of `order_id|payment_id`, constant-time compare), then asks
    Razorpay for the payment and checks order, amount and currency; captures it if only authorised; then calls
    `payments.capture`. The browser's word alone never marks anything paid.
- Apps call `payWithRazorpay` from `@qapda/payments` (opens Razorpay Checkout). Shop bill, refill, due, brand wallet
  recharge and customer checkout use it when the gateway is `razorpay`; in `mock` mode the test buttons remain.
- QA runs on Razorpay **test** keys. Live keys go only on production after a full test (go-live guide).
- Recording (migration 0065): the function calls `payments.capture_gateway`, which locks the payment, re-checks order and
  amount, and records it only if still `created`. The same Razorpay payment again → "already paid" (no second posting).
  A payment closed meanwhile (order cancelled) or a second Razorpay payment on a paid order → a row in `payments.unmatched`
  (QAPDA staff only; no ledger entry) for staff to refund or match. An authorised (uncaptured) payment on a closed QAPDA
  payment is not captured; Razorpay releases it.
- Migration 0066: if recording fails for any other reason (the owner refuses the money), it is listed in
  `payments.unmatched` too, never lost. A clash with a cancel at the same moment is retried by the function. Money already
  listed stays with staff and is not recorded by a later retry.
- Review of 0066 (function only, no migration): once Razorpay may hold the money, every failure to read it back or record
  it answers "do not pay again; ask QAPDA to check this payment" (never a bare error the app shows as failed). A statement
  timeout is retried like a lock clash.
- Next: Razorpay webhook (signed; covers a closed browser after paying) and real refunds through the Razorpay API.

## Real fee, refunds, webhook, sweep (migrations 0067–0068, decision 0042)
- Fee: `payments.capture_gateway(…, fee, tax)` books Razorpay's own `fee` (incl. GST) via `payments.capture_with_fee`;
  `gateway_tax_paise` keeps the GST part. `payments.fee_for` falls back to the configured rate.
- `payments.refunds`: one row per gateway refund (queued → sending → sent → processed / failed; `source_key` unique).
  `payments.request_refund` is called by the owning module (b2c cancel, Try and Buy at the door, customer return).
  Unmatched money is queued for a full refund automatically (trigger). Refunds never exceed the payment.
  On `processed` for unmatched money, the fee Razorpay kept is booked as `gateway_fee` (`gw-fee-unmatched:`).
- Function `razorpay` (verify_jwt off; every route checks its caller): webhook (HMAC of the raw body with
  `RAZORPAY_WEBHOOK_SECRET`; payment.captured / authorized / order.paid / refund.processed / refund.failed), sweep every
  15 minutes from pg_cron through pg_net with a shared secret (Vault `razorpay_sweep_url`, `razorpay_sweep_secret`;
  function secret `QAPDA_SWEEP_SECRET`): records paid-but-unrecorded payments, sends queued refunds (looks up Razorpay
  first so a refund is never sent twice), follows up sent refunds.
- Keys guard: `QAPDA_ENV=production` refuses non-live keys; other projects refuse live keys.
- Review of 0067 (migration 0069): the sweep asks about the open payments checked longest ago first
  (`payments.payments.gateway_checked_at`). Only a refund Razorpay refused to create is retried (at most 5 times); one
  Razorpay created and then failed stays `failed` for staff. Refunds are capped at the payment counting every refund but
  unmatched ones. On a processed unmatched refund without a Razorpay fee, the configured rate is booked. Admin →
  Reconciliation lists every refund not yet `processed`, with its status and error.
- Review of 0069 (migration 0070, 0071): the sweep also asks Razorpay about payments closed or captured in the last 3 days
  (`payments.closed_gateway_payments`, at most 30 per run; those not asked since they closed or were paid come first). Any
  other captured Razorpay payment on their orders is listed in `payments.unmatched` and refunded in full. Each run sends
  refunds first, then follows up sent ones, then checks open and closed payments, and starts no Razorpay call after 100 s.
  On an open payment every captured Razorpay payment is recorded or listed; an authorised one is captured only when none
  was captured.
- Review of 0071 (migration 0072): payments a sweep list handed out but the run did not ask about (time budget reached,
  or Razorpay did not answer a closed-payment look-up) are handed back (`payments.gateway_not_checked`, service role only)
  and come first on the next run. Every Razorpay call gives up after 15 s.
- Review of 0072: a Razorpay answer counts only when its body is readable. A refund is sent only after Razorpay has
  returned a readable list of the payment's refunds without it; anything else leaves it 'sending' for the next run.
