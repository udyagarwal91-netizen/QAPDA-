# 0020 — Customer returns and online invoices (27 Nov 2026)

PRD 13.2: Try and Buy at the door (eligible products only); standard return within 12 hours with a reason (photo); admin
approves; reverse pickup; refund once the vendor verifies; hygiene products non-returnable. PRD 20.2: reverse pickup cost
to the franchisee. PRD 19.3: the shop is the B2C seller.

**Decisions (change with Param if needed).**
1. Try and Buy is captured at checkout like every order (gateway only); pieces handed back at the door are refunded at once.
2. Photo upload for returns is not built yet (reason only).
3. Reverse pickup is done by whoever delivered (the shop's boy, or a QAPDA rider who takes the job). A QAPDA rider's pickup
   (₹30) is charged to the shop; the shop's own boy costs nothing extra.
4. Refund = the item price (not the delivery fee); the gateway fee stays with the shop. Settlement waits while a return is
   open and pays the shop only for what the customer kept.
5. The online GST invoice uses the shop's POS invoice series (one gap-free series per shop); returns get credit notes.
