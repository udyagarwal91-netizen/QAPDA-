# Online orders — plain-English test script (tested live 27 Nov 2026)

1. Store OS (Demo Shop owner) → Online orders → "Use test location" → "Go online" → "Your shop is online".
2. Admin → Riders & online orders → add "Test Rider", 90000 00015.
3. Customer app → "Use test location" → products "In stock nearby" → Test Polo Tee → White M → Add to cart → cart:
   ₹599 + ₹20 delivery = ₹619 → address → "Place order and pay" → log in with 90000 00014 → pay (test gateway) →
   order page with a 4-digit delivery code.
4. Store OS → Online orders → Accept → scan the White M piece → Packed → "Call a QAPDA rider".
5. Customer app /fleet (rider 90000 00015) → job with "earn ₹30" → Accept → scan the piece → Picked up → wrong code
   refused → the customer's code → "Delivered". The customer sees Delivered.
6. After 12 hours (or Admin "Settle delivered orders now" once 12 hours have passed): the shop is credited
   ₹599 − ₹89.85 (15%) − ₹12.38 (2% of ₹619) = ₹496.77; the rider is owed ₹30.
7. Database tests also check: far-away customers see nothing; wrong sizes refused at pick; wrong pieces refused at pickup;
   cancelled paid order refunded in full; customers see only their own orders.

## Returns (tested live 27 Nov 2026)
8. Order 2 × White M; the shop's boy delivers; at the door the customer hands one back (Try and Buy) → refunded at once;
   the customer's order page shows a TAX INVOICE for the one kept.
9. The customer taps "Return items (within 12 hours)", ticks the other, reason "Too small" → Admin → Riders & online orders
   → "Approve — arrange pickup" → Store OS: scan → Collected → scan again at the shop → "Back in stock. The customer is
   refunded." → the customer sees a credit note. Both pieces are back on the shelf; ₹1,198 refunded.

## Shop products online (database-tested 27 Nov 2026)
10. Store OS → My products → "Sell online" → Admin → Riders & online orders → "Approve". The customer app shows the item
    under "From shops near you", "Sold by Demo Shop". Order it with a brand item: the shop scans only the brand piece.
11. After settlement QAPDA keeps 15% of the brand item and 5% of the shop product; the shop gets the rest less the gateway fee.

## Acceptance timer, decline, photos (0032)
1. Customer orders; the shop sees "Accept within 4:59" counting down. Wait 5 minutes without accepting → the order leaves
   this shop and appears at the next shop with stock (or under "No shop has accepted" in Admin → Riders).
2. Shop taps "Decline — piece not on the shelf" → the order moves on; if no shop can take it, it is cancelled and refunded.
3. Admin → Riders shows each shop's acceptance rate (red below 90%).
4. Customer return: "Request return" stays disabled until a photo is added; Admin sees the photo next to the request.
