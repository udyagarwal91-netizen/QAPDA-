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
