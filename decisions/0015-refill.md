# 0015 — Refill (27 Nov 2026)

Param (26 Nov 2026): refill any product (new or the same as before), within the purchase limit; payment only through the
payment gateway (test stand-in until Razorpay is connected). PRD 18.2: he pays MRP − his refill margin; his margin is
earned only on refill; margin locked per order. PRD 19.2/20.1: he may also pay from his online-sales balance.

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **Free limit = 2 × fee − brand stock on his shelf (MRP) − goods ordered and not yet received (MRP).** The refill's
   value at MRP must fit in it. Pieces sold or treated as sold free up room.
2. Whole boxes, same box rules as the first order; no minimum refill value.
3. One unpaid refill at a time. Stock is held while waiting for payment; cancelling releases it and closes the payment.
4. Brands see a refill to pack only once it is paid.
5. Paid from the balance only when the balance covers the whole amount.
6. A paid refill cancelled before dispatch (by the shop before packing, or by QAPDA before dispatch) returns the money to
   the shop's balance with QAPDA (`refill_cancelled`), paid out in the weekly settlement — not refunded to the card/UPI.
7. Decision 0007 is now in the money code: when the margin pushes the refill price below the brand rate, QAPDA funds
   the gap (the margin account is debited); the brand always gets its full rate.
8. Overdue stock count does not block refills (warning only) until Param decides otherwise.
