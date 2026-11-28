# 0028 — Fee reserve, refill pieces returned, no referral share (27 Nov 2026)

**Param's answers (27 Nov 2026, in this session: "1 yes to all, 2 A"), to money review S1, S2, A1/A4.** Migration 0038.

1. **Fee reserve (S1).** The fee is reserved for the brand cost of every fee-funded piece the shop still holds and that
   has not passed day 30 (on the shelf, sold, or in a return box not yet received). An exit refund and a due recovery
   may use only the free part (fee held − reserve). At day 30, if the fee cannot cover a brand cost (e.g. older data),
   the rest is charged to the shop's balance as a due — `franchisee_fee_held` never goes below zero.
2. **Refill pieces returned (S2).** Refill pieces can be replaced or returned within 30 days like any piece; their
   money is the refill money, never the fee.
   - **Replace:** the refill money stays in stock clearing; the replacement pieces are paid at day 30 from that
     left-over refill money first, then the fee.
   - **Exit (Param: "A"):** the shop gets back the refill price it paid (e.g. ₹600 on an MRP ₹1,000 piece); the refill
     posting for that piece is reversed (stock clearing and QAPDA's share). Fee-funded pieces still get half their MRP.
3. **Referral share removed (A1/A4).** No territory referral share is paid. Territory routing stays (the home shop
   gets the order first; 5-minute acceptance; then the nearest shop with stock). Decisions 0023 §3 and 0025 §3 are
   superseded. PRD 19.6 updated.

Money code: fresh review before merge (CLAUDE.md rule 8).
