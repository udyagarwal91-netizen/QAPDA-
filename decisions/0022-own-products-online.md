# 0022 — The shop's own products online (27 Nov 2026)

PRD 4.3 / 19.4: own products unlimited in the POS; online listing capped (20–30, configurable) and admin-approved; the shop
sets the price; QAPDA earns a service charge on own products sold online (OPEN-QUESTIONS #3 default 5%).

**Decisions (change with Param if needed).**
1. Cap **25** per shop (setting `own_online.cap`). The owner asks; QAPDA approves or rejects with a reason.
2. Customers see approved, in-stock items as "Sold by <shop>" (no photo yet — photos come with AI listing).
3. An order with shop products goes to that shop; one shop's products per order; brand goods can be in the same order.
4. Own products are picked from the shop's own stock (no QR scan); the rider scans only brand pieces.
5. **Not returnable online** for now (the shop's own policy can be added later).
6. Settlement: 15% cut on brand goods, **5% service charge** on own goods, gateway fee on the whole payment; the rest to the shop.
