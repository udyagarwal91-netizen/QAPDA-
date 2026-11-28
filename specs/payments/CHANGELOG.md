# core/payments — changelog

## 28 Nov 2026 — Fresh review of the X1/X2 function fix (no code change)
- The refund look-up asks Razorpay for up to 100 earlier refunds (`?count=100`, X2).
- Checks: `function-check-0072.mjs` now also proves that a Razorpay refusal with an HTTP error and a JSON error body is
  still recorded as 'failed', that a cut-off, non-JSON or empty answer to the refund POST records nothing (stays
  'sending'), that a refused look-up sends nothing, and that the look-up reads `?count=100`.

## 28 Nov 2026 — Money review of 0072 (function only, no migration)
- Function: a Razorpay answer counts only if its body could be read. Before, a refund look-up whose answer was cut off
  by the 15 s timeout (or was not JSON, or had no list) read as "no earlier refund" and the refund was sent again. Now the
  refund stays 'sending' and is looked up again on the next run. A closed-order look-up cut off the same way is handed back.
- Checks: `node specs/payments/tests/function-check-0072.mjs`.

## 28 Nov 2026 — Money review of 0071 (0072)
- Payments the sweep claimed but did not reach before its 100 s budget (or whose closed-order look-up Razorpay did not
  answer) are handed back and asked about first on the next run, so a just-paid payment keeps its place in the closed
  list under load. `payments.gateway_not_checked` (service role only) changes only the sweep's `gateway_checked_at`.
- Function: every Razorpay call times out after 15 s, so one slow answer cannot carry a run past its budget.
- Checks: `db/tests/checks_0072_review.sql`.

## 28 Nov 2026 — Money review of 0069–0070 (0071)
- The closed-payments sweep looks first at payments paid or closed since they were last asked about, and watches captured
  payments for 3 days (was 2 hours), so a second payment is not left to the webhook alone. A refund Razorpay failed can no
  longer be turned back to `sent` by a late "still pending" answer.
- Function: the sweep sends refunds first and stops starting Razorpay calls after 100 s; on an open payment every captured
  Razorpay payment is recorded or listed, not only the first. Admin → Reconciliation shows failed refunds first, with counts.
- Checks: `db/tests/checks_0071_review.sql`.

## 28 Nov 2026 — Money review of 0067–0068 (0069)
- The sweep rotates through open Razorpay payments (`gateway_checked_at`), so old abandoned checkouts cannot hide a
  paid-but-unrecorded one. A refund Razorpay itself failed is no longer re-sent; staff see it. Refunds of one payment are
  capped counting failed ones too. Unmatched money from before 0067 is queued for its refund; a missing Razorpay fee uses
  the configured rate when booked.
- Function: a missing Razorpay fee is no longer read as ₹0 (falls back to the configured rate); follow-up of sent refunds
  rotates. Admin → Reconciliation lists every refund Razorpay has not confirmed yet.
- Checks: `db/tests/checks_0069_review.sql`.

## 28 Nov 2026 — Real fee, automatic refunds, webhook and sweep (0067–0068, decision 0042)
- Razorpay's own fee booked per payment; GST part kept. Refund queue sent through Razorpay; unmatched money refunded automatically.
- Webhook and 15-minute sweep in the `razorpay` function; production refuses test keys.
- Checks: `db/tests/checks_0067.sql`. Tested live on QA with Razorpay test mode (real fee recorded; automatic refund processed).

## 28 Nov 2026 — Money review of 0066 (function only)
- Razorpay function: a statement timeout (57014) is retried like a lock clash; any other failure to record the money, or to
  read Razorpay's record (before or after capture), answers 503 "do not pay again; ask QAPDA to check this payment"
  instead of a raw 409/402/500 the app showed as "failed". No migration: 0066 needs no change.

## 28 Nov 2026 — Money review of 0065 (0066)
- `payments.capture_gateway`: if recording the money fails (the bill, refill, due, order or recharge refuses it), the
  Razorpay payment is listed in `payments.unmatched` instead of being lost; nothing is posted. A lock clash with a cancel
  at the same moment is passed back, and the function retries (then the money is recorded, or listed if the cancel won).
  A Razorpay payment already listed is never recorded later by a retry; it stays with staff. Missing inputs are refused.
- Function: sends Razorpay's own amount to the database check; retries a lock clash up to 3 times, then answers
  "do not pay again; ask QAPDA to check".
- Checks: `db/tests/checks_0066_review.sql` (also proves QAPDA staff can read the unmatched list).

## 28 Nov 2026 — Money review of 0064 (0065)
- `payments.capture_gateway` (server only): checks the payment is still open and records it under one row lock; a retried
  verify of the same Razorpay payment answers "paid".
- `payments.unmatched`: money Razorpay took for a payment that was already closed or already paid is listed for QAPDA staff
  (posts nothing). The function no longer captures an authorised payment whose QAPDA payment is closed.
- Function input checks (payment, order, payment id and signature formats); Razorpay's record is read back after capture.
- Checks: `db/tests/checks_0065_review.sql`.

## 28 Nov 2026 — Razorpay test-mode checkout (0064, decision 0041)
- Edge Function `razorpay` (create order, verify signature and payment with Razorpay, then capture).
- `payments.attach_order` (server only). `payWithRazorpay` client helper; wired into Store OS, Brand Panel and Customer app.
- Checks: `db/tests/checks_0064_razorpay.sql`.
