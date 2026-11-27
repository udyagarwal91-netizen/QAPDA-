# 0023 — Territories, QAPDA prices and negotiation (27 Nov 2026)

PRD 19.6 (protected catchment, home franchisee first, 3% referral share), 17.3 (QAPDA fixes selling price and offers on
brand goods; offers funded from the online cut; negotiation of refill margin and online cut; all logged).

**Decisions (change with Param if needed).**
1. Territories are circles set by QAPDA (centre + radius by city type: metro 2 km, tier 2 3 km, tier 3 5 km); no overlaps.
   Map polygons and PIN-code lists come with the maps integration. Territory performance reviews are not automated yet.
2. Routing: the home shop gets an online order if it has every item; otherwise the nearest shop with stock. The 5-minute
   acceptance timer and re-routing on no answer are not built yet (QAPDA can cancel and the customer re-orders).
3. Referral share **3% of the brand goods kept**, from the fulfilling shop to the home shop, at settlement. The "never below
   the 20% floor" guard is not applied yet (3% on a 15% cut keeps shops well above it).
4. Offers: a % off MRP for all brand goods, a category or a brand, with dates; biggest discount wins. Online: the shop is
   credited as if sold at MRP (QAPDA's cut absorbs the offer). In the shop: the POS shows the offer price and the discount
   comes from the shop's margin, as the PRD says shops see before a campaign starts.
5. Negotiation: the shop asks; QAPDA accepts, counters (applies at once) or rejects with a reason; refill margin goes into the
   retailer-level rate rule, online cut into the shop's terms. Campaign opt-in for own goods is not built yet.

**Superseded (27 Nov 2026):** the territory referral share was removed by Param — decision 0028.
