# 0018 — Online orders and delivery (27 Nov 2026)

PRD 5 (customer app), 6 (fleet), 16.4 (piece-wise forward flow), 17.3 (QAPDA prices and cut), 19.1 (sell online,
deliver), 20.2–20.4 (postings, return window, weekly cycle).

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **Customer app is a web app** (qapda-customer.vercel.app) for now; the installable apps come with the Expo account.
2. **Location:** the phone's GPS or a test location; straight-line distance; each shop sells within 5 km (its setting).
   Maps, address search and routing plug in later (Google Maps / Mappls).
3. **One order = one shop:** the nearest online shop that has every item. Brand goods only for now; shop's own products
   online (capped, admin-approved, PRD 19.4) come next.
4. **Price = MRP** (QAPDA's price); delivery fee by slab: below ₹500 → ₹40, below ₹1,000 → ₹20, else free; **QAPDA cut
   15%** (OPEN-QUESTIONS #3 default); **rider ₹30 per delivery**; return window **12 hours** — all one setting (`b2c_terms`).
5. **Payment only through the gateway** (no cash on delivery, PRD 5.3); the customer's test-gateway buttons stand in.
6. Customers can cancel (full refund) until the shop accepts; the shop can cancel until it packs. The gateway refund call
   plugs in where the refund is posted.
7. **Delivery code:** 4 digits shown to the customer; the shop's boy or the rider enters it at the door.
8. **Riders:** QAPDA staff add them (Admin → Riders); they log in on the customer app at /fleet; the job list is everyone's
   waiting orders, nearest shop first; the rider scans the pieces at pickup. Live GPS tracking and auto-assignment with
   re-assignment on decline come with the Fleet app.
9. **Settlement:** 12 hours after delivery (hourly job): `online_sale` (QAPDA cut + gateway fee; the rest to the shop) and
   `delivery_fee` (own boy → shop; QAPDA rider → rider ₹30, QAPDA keeps or tops up the rest).
10. Not built yet: customer returns after delivery (reverse pickup), try-and-buy, GST invoice for online sales, SMS /
    WhatsApp order updates.
