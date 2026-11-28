# 0017 — Day-30 close and weekly settlement (27 Nov 2026)

PRD 17.1/18.1: brands are paid their full rate at day 30 for pieces not returned; first stock out of the fee. PRD 20.4:
weekly run; positive → QAPDA pays; negative → the shop pays by UPI within 3 days, else recovered from the fee and Refill
blocked until back in credit.

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **Day-30 funding:** pieces from the first order and replacement orders debit the shop's fee held; refilled pieces
   debit stock clearing (already paid by the refill). The brand rate is the one locked on the order.
2. **Runs daily** by the database scheduler (00:35 India time); QAPDA staff can also run it.
3. **Weekly run is started by QAPDA staff** (Admin → Settlement runs) from all balances up to that moment.
4. **Payouts are bank transfers recorded with the UTR** until RazorpayX payouts are connected; RazorpayX will confirm
   through the same step (`settle.mark_paid`).
5. **Dues are paid through the payment gateway** (UPI); after the 3 days QAPDA staff press "Recover from fee".
6. Second-approval for large payouts (core/ledger `approvalThreshold`) is not enforced yet.
