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

## Own products (tested live 26 Nov 2026)
11. Owner → "My products" → "Add a product": Cotton socks, Black, Free, ₹99, HSN 6115, GST 5%, 3 in stock, barcode empty →
    listed with a QAPDA code (e.g. SK386NVD) and "3 in stock".
12. Add "Leather belt" at ₹699 with MRP ₹599 → "Selling price cannot be more than the MRP". Change to ₹499, GST 18%,
    barcode 8901234567890 → listed with 0 in stock.
13. Belt → "Stock & labels" → 2 → "Add to stock" → "Leather belt: 2 in stock".
14. Socks → 3 → "Print labels (roll)" → a PDF of 3 labels; each QR reads the socks code.
15. Sell: type the socks code three times → one line "× 3"; a fourth → "only 3 in stock". Add the belt's barcode and a
    brand piece → "Bill — 5 pieces", total ₹1,395. Cash → invoice: socks "Own product · Qty 3 × ₹99" at 5%, belt at 18%
    (CGST 9% + SGST 9%), the brand piece at 5%.
16. Return the socks line → credit note ₹297; socks back to 3 in stock.
17. Cashier → "My products (stock)": can count stock and print labels; no "Add a product" or "Edit".

## Offline billing (0033)
1. Open Sell while online (the stock list is saved). Turn off Wi-Fi / mobile data. Banner: "No internet — cash bills only".
2. Scan a piece → rings up at QAPDA's price "(offline)". Only the Cash button shows. Pay → "Cash bill saved on this phone".
3. Scan the same piece again → "already in an offline bill".
4. Turn the network back on → "Offline bills sent: 1"; Today's sales shows the bill with its invoice number.
5. Sell a piece offline that was also sold online meanwhile → after sync it shows "not recorded"; Admin → Offline bills lists it; close it with a note.
6. Reload the page with no internet → the Store OS still opens.
