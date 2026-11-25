# Admin — plain-English test script (step 3, for Param)

Open https://qapda-admin.vercel.app, log in with **90000 00001** (code 246810, then your authenticator app).
The demo data in qapda-qa is listed in `specs/auth/tests/plain-english.md`.

## Approvals
1. Approvals shows every brand and franchisee waiting, oldest first, with GST number and document count.
2. Open one: details as the applicant typed them, and each document as a button. A document opens in a new tab;
   the link stops working after 5 minutes; the view is in the audit log. Without the link the file cannot be opened.
3. Reject without a note → refused. Reject with a note → the applicant sees "QAPDA asked for changes: <note>".
4. Approve → the brand can now list products and trade. QAPDA Ops can do the same; brands and shops never can.

## MRP approvals
5. Products with MRPs waiting appear grouped, with the brand's competitor references (e.g. Jockey ₹399).
6. Type an MRP lower than twice the brand rate → warning "too low for the brand rate"; it cannot be approved.
7. Approve as proposed, or type QAPDA's MRP and "Approve at this MRP". Reject needs a note.
8. A product cannot go live while any of its MRPs waits. If the brand later changes an approved MRP, it comes back here,
   and franchisees stop seeing that SKU until it is approved again.

## Rate settings (refill margin)
9. In force now shows the global 40% and every override. Set Category "Accessories" 30% with a reason → appears.
10. A margin below 20% is refused. Above 50% shows "QAPDA pays the difference" and asks to confirm (decision 0007).
11. A retailer at 60% beats his tier, category, brand and the global margin. Remove it → he falls back to the next level.
12. The change log keeps every line, newest first; nothing is ever edited. Orders keep the margin they were placed with.

## Fee tiers
13. ₹10,000 / ₹20,000 / ₹50,000 / ₹1,00,000 tiers with limits ₹20,000 / ₹40,000 / ₹1,00,000 / ₹2,00,000.
14. Add ₹2,00,000 → limit ₹4,00,000 shown before saving. Below ₹10,000 or above ₹10,00,000, or a duplicate → refused.
15. Retire a tier → it stays listed as Retired; existing franchisees keep it.

## Switches
16. Each screen shows "switched off" until QAPDA turns on its switch (on in qapda-qa for testing).
