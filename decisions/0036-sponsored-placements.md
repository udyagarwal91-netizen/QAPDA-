# 0036 — Sponsored placements (27 Nov 2026)

PRD 14.4: "In-app ads — sponsored placement of brand products in the Retailer Store OS and Customer App — per campaign /
per impression". Migration 0050 (money code: charges the wallet through `engage.spend`; fresh review before merge).

**Decisions (change with Param if needed).**
1. **Priced per day, not per view.** Views come from public pages and anyone could inflate them, so they are counted
   for the brand's report only. Rate card: ₹200 per day (placeholder; QAPDA sets it in Admin → Wallet, AI & WhatsApp).
2. A brand owner picks a live product, where to show it (customer app, shops' Store OS catalogue, or both) and 1–60
   days. Day 1 is charged at once; each later day at 00:20 IST. One running placement per product.
3. A day the wallet cannot pay pauses the placement; nothing is owed. The brand can stop any time; days not started are
   not charged (today's charge stays).
4. Sponsored products are shown first, labelled "Sponsored". Switch `engage.ads`.
