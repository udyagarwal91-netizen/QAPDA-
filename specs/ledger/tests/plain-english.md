# Ledger — plain-English test script (Stage 2, for Param)

Each line is a situation and the result you should see. Every one of these is also an automated test.

1. A ₹200 MRP piece, brand at ₹100. Refill rate shows ₹120; retailer margin ₹80.
2. A brand tries to list that piece at ₹101. Refused: "Brand rate cannot exceed 50% of MRP".
3. Customer buys it online at MRP, pays ₹200; gateway takes ₹4. After the return window:
   retailer ₹76, brand ₹100 (at day 30), QAPDA ₹20.
4. QAPDA runs a ₹40 campaign from the retailer's margin. Retailer gets ₹40 — the 20% floor. A ₹40.01 campaign is refused.
5. Retailer chooses to give another ₹15 off. Allowed: his margin falls below 20% by his choice.
6. Same piece sold for cash in the shop. Retailer owes ₹120 that week.
7. Same piece sold in the shop on the QAPDA UPI QR. Retailer is owed ₹76.
8. Stock audit: a piece is missing. Retailer is charged ₹120, as if sold for cash.
9. Retailer's own ₹500 product sold online, ₹25 service charge, ₹10 gateway. Retailer gets ₹465.
10. Own delivery boy delivers; customer paid ₹30 delivery. Retailer gets ₹30.
11. QAPDA fleet delivers; customer paid ₹30, rider earns ₹25. Rider ₹25, QAPDA ₹5.
12. Another franchisee fulfils an order in F1's territory for ₹200 at 3% referral. F1 gets ₹6, the other loses ₹6.
13. Franchisee with a ₹10,000 fee returns ₹20,000 MRP of goods within 30 days. Gets ₹10,000 back. Returns ₹5,000 → ₹2,500.
14. Weekly run: brand owed ₹10,000 with a ₹5,000 approval threshold → payout waits for a second approver.
15. Franchisee owes ₹284 → due in 3 days. Not paid by day 4 → ₹284 taken from his fee; Refill blocked.
16. Try to edit or delete any ledger line. Refused by the database.
17. The same payment notification arrives twice. Posted once only.
