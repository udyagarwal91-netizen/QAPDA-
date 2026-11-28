# Ledger — plain-English test script (Stage 2, for Param)

Each line is a situation and the result you should see. Every one is also an automated test.

1. Franchisee pays ₹10,000 fee → can pick ₹20,000 of goods at MRP. Fee ₹20K → ₹40K; ₹50K → ₹1 lakh; ₹1 lakh → ₹2 lakh.
2. Brands of his first ₹20,000 stock are paid ₹10,000 at day 30, out of his fee. QAPDA's cash never goes below zero.
3. He sells ₹8,000 MRP and refills it at a 40% margin → pays ₹4,800. Brands get ₹4,000, QAPDA keeps ₹800.
4. Same refill at a 30% margin → pays ₹5,600; QAPDA keeps ₹1,600.
5. A 55% margin on a brand at 50% → refused (refill price below brand cost). A 15% margin → refused (below 20%).
6. Online sale ₹200 with a 15% agreed cut → QAPDA ₹30, gateway ₹4, retailer ₹166.
7. Aggressive offer at ₹150 with a 10% cut → QAPDA ₹15, retailer the balance.
8. He uses his ₹166 online balance to refill that piece at ₹120 → ₹46 left to be paid out.
9. His own ₹500 product online, 5% service charge, ₹10 gateway → he gets ₹465.
10. Shop cash sale → nothing posted. Shop UPI sale ₹200 on the QAPDA QR → he gets ₹196.
11. He returns all ₹20,000 of goods within 30 days → gets ₹10,000 back. Returns ₹5,000 → ₹2,500.
12. Weekly run: brand owed ₹10,000 with a ₹5,000 approval threshold → waits for a second approver.
13. He owes ₹80 reverse freight → due in 3 days; unpaid by day 4 → taken from his fee.
    If a ₹100 online sale comes in first (he now owes ₹2,900 of a ₹3,000 due), paying charges ₹2,900 and recovery takes
    ₹2,900 (only from the free fee); Refill opens again. If he owes nothing any more, Pay and Recover are refused.
14. Try to edit or delete any ledger line → refused by the database. Same payment notice twice → posted once.
15. His fee holds ₹240 for two first-stock pieces (₹120 brand each). He sent a refill piece back for Replace (₹120 left
    over) and ordered a ₹120 replacement. On exit he returns one first-stock piece (MRP ₹300) → gets ₹120 back (not ₹0);
    after day 30 his fee is ₹0 and every brand is paid (0047).
16. Fee ₹300, two first-stock pieces (₹120 brand each). One goes back for Replace and is accepted; a ₹180 due is
    then recovered → only ₹60 is taken from the fee (₹120 stays for the replacement). He orders the ₹120 replacement;
    after day 30 his fee is ₹0, every brand is paid and no new due appears (0049, decision 0035).
17. Same shop packs a Refund (exit) box and then cancels it → he is not leaving, so the ₹120 stays reserved (0051).
    While the box is only packed, a ₹180 due recovers only ₹60 (0054). Once a Refund box is sent, unused Replace credit
    is released (decision 0034 §3).
18. He returns ₹600 MRP (₹300 brand) for Replace and uses the whole ₹600 credit on goods with a ₹240 brand cost →
    nothing more stays reserved for Replace (0051; before, ₹60 stayed locked until he left).

## Statements and disputes (0060)
1. Shop owner → My money → a statement → See lines: each sale / charge with its date and piece; Download (CSV) on the web.
2. Write what is wrong → Dispute → "money is held". Admin → Settlements → Disputed statements: Start payout is refused until Decide.
3. A statement older than 7 days → Dispute → "The 7-day dispute window … has closed".
4. Admin → Reconciliation → today: payments total; "Everything matches" (or the payment that has no ledger entry).
5. (0061) Last week ₹3,000 was owed and not yet paid; this week ₹2,000 more sold → the new statement is ₹2,000. The CSV
   shows Opening balance ₹3,000, the ₹2,000 of lines, Closing balance ₹5,000, On earlier statements ₹3,000 — it adds up.
6. (0061) Shop pays a due by UPI, cancels, pays again and it goes through → Reconciliation shows no mismatch for the
   cancelled try. A payment whose ledger entry is for a different amount shows "ledger entry amount differs".
7. (0063) Shop owes a ₹150 due, now past its date → Refill is blocked. Dispute it → Refill opens again while QAPDA checks.
   Admin decides "due stands" → Recover from fee is refused for 3 days ("The shop has until …"); Refill stays open until then.
8. (0063) After the decision, Dispute the same statement again → "This statement is already disputed".
