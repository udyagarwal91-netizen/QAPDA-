# 0012 — Shop POS and the payment gateway (26 Nov 2026)

**Param (26 Nov 2026):** build the full POS before refill; payments are collected **only through a payment gateway**
(Razorpay) — build it against a test stand-in now, Param connects Razorpay when needed; refill may include any product
(new or the same as the first order), within the purchase limit.

**Built now (POS core).** Scan pieces → QAPDA's price → optional customer mobile → cash / UPI / card → GST invoice;
today's sales; returns with credit notes. Next POS parts: own products, stock screen and stock audit, offline billing.

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **Price = MRP** until QAPDA price rules (city / category / campaign) exist. Worked out in the database; the counter has
   no price or discount field.
2. **UPI and card only through the gateway** (`payments.payments`). The bill completes, the pieces are sold and the
   invoice number is used only when the gateway confirms the money; a failed or abandoned payment uses no number.
   In QA the gateway is a test stand-in (`payment_gateway.mode = mock`, Admin → Payments); its buttons are refused once
   the mode is `razorpay`. The live Razorpay webhook (an Edge Function, signature checked) will call `payments.capture`.
3. **Gateway fee 2%** (PRD 20.3 example), set in Admin → Payments; worked out like core/ledger `pctOf`.
4. **Money:** a captured UPI / card sale posts `pos_digital_payment` exactly as core/ledger `posDigitalPayment`
   (QAPDA holds amount − fee; the shop is owed amount − fee). Cash posts nothing (PRD 20.2).
5. **GST invoice:** issued in the shop's name from its approved KYC (legal name, GSTIN, address). Walk-in sale = within
   the state: CGST + SGST, half each, from the product's GST %, inside the MRP. Numbers `INV-2627-000001`, one gap-free
   series per shop and financial year (April–March); credit notes `CN-2627-000001`.
6. **Returns:** any time, by the shop's own policy (PRD 19.3). Pieces go back to stock as they were; a credit note is
   issued; **the shop refunds the customer in cash, also for UPI / card bills** (the digital money stays credited to the
   shop). Gateway refunds can be added later if Param wants them.
7. **Who sells:** shop owner and cashier.
8. **The ledger balance check now always sees every line** (it ran with the poster's rights; row-level security hid
   QAPDA's own lines from a shop and made a balanced entry look unbalanced). Found by the database tests.
