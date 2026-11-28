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

## Stock and stock count (tested live 26 Nov 2026)
21. A brand piece received 26 days ago → Home: "1 brand piece closes for return within 5 days" → "See stock".
22. Stock: "26 brand pieces · ₹15,574 at MRP", "Stock count due"; the piece shows "day 26 · return closes in 4 days";
    one at day 31 shows "no longer returnable". "Closing 1" shows only that piece.
23. "Count stock" → "Start counting" → scan 24 of the 26 → "24 of 26 counted". Scan one again → "Already counted".
    Scan a sold piece → "is sold — it should not be on your shelf".
24. "What is still missing?" → "2 not counted yet" with their codes → owner: "Finish — 2 not found" → confirm →
    "24 of 26 brand pieces found", the 2 treated as sold. Stock now 24; the count is no longer due.
25. A cashier can count but not finish; "Stop without changing anything" changes nothing (database tests).

## Refill (tested live 27 Nov 2026)
26. Demo Shop (limit ₹20,000, ₹14,376 of stock, nothing on the way) → Home → "Refill — buy more" → Test Polo Tee →
    White → 2 boxes → Go to cart: "Refill ₹4,792 at MRP", "Free in your limit: ₹5,624", "You pay ₹2,875.20 (you earn
    ₹1,916.80…)", each line "your margin 40%".
27. "Pay ₹2,875.20 by UPI" → test gateway → "I have paid (test)" → My orders: "Refill · ₹4,792 at MRP (paid ₹2,875.20)",
    "Waiting for the brand". The brand sees it to pack. The ledger has one refill_paid entry.
28. A refill bigger than the free limit, two unpaid refills, a balance too small, paying a cancelled refill — all refused
    (database tests). Cancelling a paid refill returns the money to the shop's QAPDA balance.

## Returns: replace and refund (tested live 27 Nov 2026)
29. Owner → "Send goods back" → "Replace" → scan a piece received 31 days ago → "Past the 30-day return window".
30. Scan 4 pieces received this week → "4 pieces · ₹2,396 at MRP · replace credit up to ₹2,396" → "Pack return boxes" →
    "1 return box packed" → "Print box label" (PDF) → "Mark sent" → "On the way to the brand".
31. Brand Panel → Returns → "1 box on the way" → "Box arrived — check it" → scan the 4 → "Confirm — all here" →
    "4 of 4 back in stock".
32. Shop → Send goods back: "Replace credit ₹2,396" → "Order replacements" → one box (₹2,396) → cart: "Order as replacement
    — no payment" → My orders: "Replacement · ₹2,396", waiting for the brand.
33. Refund (exit): the brand finds 1 of 2 pieces → the shop is credited half of that piece's MRP from its fee; the missing
    piece is raised to QAPDA. Reverse freight set in Admin is debited per box (database tests).

## Day 30 and weekly settlement (tested live 27 Nov 2026)
34. Admin → Settlement runs → "Run day-30 close now" → "1 piece(s), brands owed ₹…" (the piece received 31 days ago).
35. "Run weekly settlement" → the brand's payout appears → enter UTR → "Mark paid" → "Paid · UTR…".
36. Brand Panel → Settlements: the statement shows "Paid · UTR…". Shop → My money: balance, fee held, statements.
37. A shop that owes: "Pay ₹… by UPI" (test gateway) → paid; or after 3 days Admin "Recover from fee"; Refill is blocked
    while it is overdue (database tests).

## Problems decided, reports (tested live 27 Nov 2026)
38. Admin → Orders → an open receiving problem → decision + reason → Decide → it disappears from the open list; the shop
    and the brand see "Decided".
39. Admin → Stock age: Demo Shop's pieces by day bands. Admin → Audit log → the decision is listed (filter by action).
40. Brand Panel → Consignment stock: pieces at Demo Shop, value at the brand's rate, returnable / closing / past 30 / sold.
