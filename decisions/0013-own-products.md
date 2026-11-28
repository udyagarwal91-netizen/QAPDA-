# 0013 — The shop's own products (26 Nov 2026)

PRD 19.2 and 19.4: unlimited own products in the POS and stock; the shop sets their price; labels from the app;
existing barcodes can be used; online listing (capped, admin-approved) comes with online selling.

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **Only the owner adds products and sets prices**; the cashier sells and counts stock in or corrects it.
2. One own item = one sellable variant (name · colour · size), counted by quantity (not one QR per piece like brand goods).
3. Each item has a code: a QAPDA code (`S` + 7 characters, never mistaken for a brand piece) printed on QR labels, or the
   barcode already on the goods (typed, USB scanner, or the phone camera where the browser reads barcodes).
4. HSN (4–8 digits) and GST (0 / 5 / 12 / 18 / 28%) are the shop's, printed on the invoice. Optional MRP: the price may
   not exceed it.
5. Stock never goes below zero; every change (added, correction, sold, returned) is logged with who and when.
6. Returns of own products take back the whole bill line (all of that item); the shop refunds in cash (as decision 0012).
7. No money posts for own products sold for cash; a UPI / card bill is paid to the shop like any POS bill (0017).
