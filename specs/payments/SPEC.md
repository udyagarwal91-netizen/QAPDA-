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
