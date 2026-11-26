# Store OS — joining and fee — plain-English test script (for Param)

Open https://qapda-store-os.vercel.app on your phone. Test numbers use code **246810**.
QAPDA Admin: https://qapda-admin.vercel.app with **90000 00001**.

1. **New shop**: log in with 90000 00007 (or 00008, 00009, 00012, 00014, 00015). Tap "Register my shop" → set up the
   authenticator app first (shop owners handle money) → fill shop name, GST, PAN (must match GST), authorised person,
   address, add the GST certificate and PAN card → Submit. Home shows "QAPDA checks your KYC".
2. In Admin → Approvals, approve the shop.
3. **Pay the fee**: in the shop app, "Pay the franchisee fee" → choose a tier (₹10,000 → goods worth ₹20,000 at MRP) →
   QAPDA's bank details are shown (in testing: "QAPDA TEST ACCOUNT - DO NOT PAY" — do not send money) → enter a bank
   reference (any 8–22 letters/digits in testing) → "Send to QAPDA". Home shows "QAPDA is checking your payment".
   A wrong-looking UTR, a future date, or a UTR already used is refused.
4. In Admin → Fee payments, find the payment by UTR → "Confirm — money received" (or Reject with a reason the shop sees).
5. The shop app now shows **Your purchase limit ₹20,000**. "Upgrade my tier" → ₹50,000 tier asks for only the ₹40,000 difference.
6. Demo Shop (90000 00005) is already approved and has paid ₹10,000 in testing.

## First order (26 Nov 2026)
7. Demo Shop (90000 00005, limit ₹20,000): Home → "Buy from brands — first order" → choose a product → box type →
   colour → number of boxes → Add to cart. A box without the colour chosen cannot be added.
8. Cart shows the total at MRP and a bar against the limit. Under 95% it says how much more to add (e.g. 7 boxes of
   ₹2,396 = ₹16,772 → "Add goods worth ₹2,228 more"); over 105% it says how much to remove. "Place order" works only
   between 95% and 105% (₹19,000–₹21,000).
9. After placing: My orders shows each brand's part ("Waiting for the brand") and "Cancel this order".
10. Brand Panel (90000 00002) → Orders → the order with ship-to, what goes in each box and a pick list → "Start packing".
    The shop now sees "Brand is packing" and can no longer cancel.
11. Admin → Orders: the order with its share of the limit (e.g. 96%) → Cancel a brand's part with a reason → the shop sees
    "Cancelled: <reason>" and the brand's stock is back.

## Receive by box (26 Nov 2026, tested live)
12. Demo Shop owner (90000 00005) → Home → "Receive goods (scan box)" → "Scan with camera" → hold the box label up.
    The screen shows "Box 1 of 8 · Demo Brand (test)", 4 pieces by product, colour and size.
13. "Receive all 4 pieces" → "4 pieces added to your stock … 7 more box(es) to come".
14. Scan the same box again → "already received". Scan a piece sticker → "That is a piece sticker". Type "HELLO" → "not a QAPDA code".
15. Type box 2's code with a space in the middle → it opens. "Something is missing" → scan 3 of its 4 pieces (a piece from
    another box → "not in this box"; the same piece twice → "already scanned") → "Receive 3, report 1 missing" → confirm.
    The missing piece is listed as reported; it is not in the shop's stock.
16. The cashier (90000 00006, no authenticator) can receive boxes too.
17. My orders → "Boxes received: 6 of 8" → "The other boxes have not come" → the order shows the problem "QAPDA is looking into it".
18. Brand Panel → the order → "Receiving problems" lists both. Admin → Orders → "Receiving problems — 2 open", decide-by date.
19. The last two boxes arrive later and are received → the brand's part shows "Received".
20. Another approved shop scanning Demo Shop's box → "addressed to another shop. Do not open it" and QAPDA and the brand see it. (Checked by the database tests; QA has no second approved shop yet.)
