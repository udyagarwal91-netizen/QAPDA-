# 0019 — Deciding problems; stock reports (27 Nov 2026)

PRD 20.5: brand–retailer disputes decided by QAPDA from the scan log within 7 days; the decision posts to both accounts.

**Decisions (change with Param if needed).**
1. A decision moves the pieces, not money directly: **with the shop** (added to its stock, clock starts now; the brand is
   paid at day 30 as usual), **back with the brand** (into its stock), or **lost** (written off; nobody is paid, nobody
   pays). Money follows the pieces through the day-30 close. A charge to the courier comes with the logistics contract.
2. A reason is required and is shown to both sides; every decision is in the audit log.
3. Reports: Admin "Stock age" (shop × brand, by day bands) and "Audit log"; Brand "Consignment stock" (per shop: on the
   shelf, value at the brand's rate, returnable, closing, past day 30, sold, on the way).
