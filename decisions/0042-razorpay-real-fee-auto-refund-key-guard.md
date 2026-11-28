# 0042 — Razorpay: real fee, automatic refunds, no test keys on production (28 Nov 2026)

**Param's answer: "Q1 yes, Q2 auto, Q3 yes"** (money review of 0064, R6, R1, R7). Migrations 0067–0068 and the
`razorpay` function (money code; fresh review before merge).

1. **Real fee.** QAPDA books Razorpay's own fee for each payment (which includes GST on the fee) as its cost, not a flat
   rate. The GST part is kept on the payment (`gateway_tax_paise`) so the accountant can claim it as input credit; how it
   is finally booked is the CA's call. The configured rate stays only for the test stand-in and as a fall-back.
2. **Automatic refunds.** Money Razorpay took that QAPDA cannot match (order already cancelled or already paid) is refunded
   in full automatically; the fee Razorpay keeps is QAPDA's cost. Customer refunds QAPDA already books (online order
   cancelled, Try and Buy at the door, customer return) now go back to the customer's payment through Razorpay.
   Refill and due money going back to a shop still goes to the shop's balance (no change). Staff see every case in
   Admin → Reconciliation; one named staff member watches that list (Param to name).
3. **Keys guard.** Production (`QAPDA_ENV=production`) refuses anything but live keys; any other project refuses live keys.

Also: a signed Razorpay webhook and a 15-minute sweep, so a payment is recorded even if the browser closes after paying,
and refunds are sent and followed up without anyone pressing a button.
