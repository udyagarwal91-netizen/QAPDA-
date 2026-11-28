# Plain-English tests — wallet, AI, WhatsApp

Automatic: `db/tests/checks_0029.sql` (run by `pnpm db:test`), `core/engage/engage.test.ts`.

1. Brand owner (9000000002) → Wallet & AI. Wallet shows ₹0. AI "Run" says not enough credits.
2. Recharge ₹400 → refused (min ₹500). Recharge ₹1,000 → test gateway → "Pay (test)" → wallet shows ₹1,000.
3. Recharge again and choose "Payment fails (test)" → nothing added.
4. AI: pick a product, "Write title and description" (₹5) → confirm → a description appears; wallet ₹995.
5. AI: "Model photo" (₹20) → "refunded" note; wallet still ₹995.
6. WhatsApp campaign to shops → cost shown first → queued; wallet drops by 50p × shops.
7. Admin (9000000001) → Wallet, AI & WhatsApp: change description rate to ₹7 → brand's AI tool now shows ₹7.
   Send a QAPDA campaign → free; outbox lists the messages as queued.
8. A shop owner cannot send campaigns (no screen; the database refuses).
9. Customer site /whatsapp: "hi" → asks for location; Share location → list of nearby goods with the app link.

## Sponsored placements (0050)
1. Brand owner → Wallet & AI → Sponsored placement: pick a live product, "Both", 3 days → confirm the cost → wallet drops by ₹200.
2. Customer app /shop: that product is first and says "Sponsored". Store OS → Buy from brands: same.
3. Stop → status stopped; no more days charged.
4. Press "Start" twice quickly on the same product → one placement, wallet drops by ₹200 once (0052).
5. Stop a placement → the next morning it is not charged and the wallet does not drop (0052).
6. A 3-day placement → after day 3 it shows "ended"; the wallet dropped by exactly ₹600 in all (0052).
7. Staff run the daily job for yesterday (a night it was missed) → nothing is charged; yesterday was not shown (0054).
8. QAPDA switches sponsored placements off → the next morning no placement is charged and the wallet does not drop; switch on again → it is charged from that day (0055).
9. A 2-day placement on its last paid day; staff run the daily job for an earlier date → the placement is still shown today (0055).
10. Sponsored placements off for everyone, but switched on for one brand only → that brand presses Start → "Sponsored placements are not open yet"; the wallet does not drop (0056).
11. The product of a running placement is archived; the next 00:20 job → the placement shows "paused", the wallet does not drop, customers do not see it (0057).
12. The brand stops a placement in the afternoon → it is still shown until midnight; the next night nothing is charged (0057).
13. The brand stops a placement and presses Start for the same product the same day → "already shown until midnight … start the new placement tomorrow"; the wallet drops by only one day (0058).
