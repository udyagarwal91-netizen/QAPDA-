# POS — plain-English test script (tested live 26 Nov 2026 on the web version, phone size)

Demo Shop owner 90000 00005 (authenticator) or cashier 90000 00006. Admin → Payments shows "Test gateway".
1. Home → "Sell (POS)" → "Scan with camera" → hold a piece sticker up. It rings up: "Test Polo Tee … — ₹599".
2. Type a second piece's code → "Bill — 2 pieces". Type the first again → "already in this bill". Type a piece that is
   not in the shop → "not in your stock". There is no field to change a price.
3. Customer mobile 98765 43210 → "Cash ₹1,198" → confirm → tax invoice INV-2627-000001: shop name, address, GSTIN,
   HSN, taxable + CGST 2.5% + SGST 2.5% per piece, total ₹1,198 and in words, paid by cash. Print and Send on WhatsApp.
4. "Customer is returning pieces" → tick one → reason → "Take back 1 piece(s)" → "Credit note CN-2627-000001: give the
   customer ₹599 in cash". The piece is back in stock and can be sold again.
5. New bill → one piece → "UPI (QAPDA QR)" → "Waiting for UPI payment", TEST PAYMENT GATEWAY notice → "Customer paid
   (test)" → invoice INV-2627-000002.
6. New bill → "Card" → "Payment failed (test)" → message → "Cancel this bill" → the piece stays in the cart → Cash →
   invoice INV-2627-000003 (no number lost to the failed card).
7. "Today's sales": cash in the drawer ₹1,198 (after the return), UPI and card ₹599, 3 bills, the cancelled one listed.
8. The cashier sells in cash too (invoice 4). Admin → Payments: one captured, one failed, both marked "test".
9. Database: the UPI sale posted once — QAPDA holds ₹587.02, the shop is owed ₹587.02 (₹599 less 2%); cash posted nothing.
10. Admin → Payments → set "Razorpay (live)": the test buttons are refused (checked in the database tests).
