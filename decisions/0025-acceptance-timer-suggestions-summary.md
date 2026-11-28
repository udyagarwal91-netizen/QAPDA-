# 0025 — Acceptance timer, refill suggestions, daily summary, return photos (27 Nov 2026)

PRD 19.6 (order routing, 5-minute acceptance, stock-out refill suggestion), 19.3 (daily WhatsApp summary), 9 (return photo).
Migration 0032. No new ledger postings.

**Decisions (change with Param if needed).**
1. **Timer:** a paid online order must be accepted within 5 minutes (setting `b2c_terms.accept_minutes`). A job runs every
   minute; an order not accepted moves to the nearest other online shop that has every piece. Shops already offered it are
   skipped. If no shop can take it, it stays with the last shop and shows on Admin → Riders as "No shop has accepted" for
   QAPDA to chase or cancel. Orders with the shop's own goods never move (only that shop has them).
2. **Decline:** a shop can decline with a reason ("piece not on the shelf", "shop closed"). The order moves on; if nobody
   can take it, it is cancelled and the customer refunded in full (the existing cancel / refund).
3. **Referral share:** a home shop that was offered the order and let the timer run out or declined it **does not** earn
   the 3% referral share on that order. (The PRD pays the referral when "another franchisee" fulfils; we read it as not
   rewarding a missed order.) **ON HOLD (money review A1):** the PRD as written keeps the referral for the home shop; migration 0035 restored that. Param to decide.
4. **Acceptance rate:** accepted ÷ offered per shop over 30 days, shown to QAPDA (territory condition ≥ 90%).
5. **Refill suggestions:** per SKU, pieces sold in the shop + sold online + missed online (orders from the shop's territory
   that went to another shop) in the last 14 days, minus pieces on the shelf; shown in the refill cart. Not added to the
   cart automatically.
6. **Daily summary:** at 9:05 pm IST, one WhatsApp message per approved shop owner: shop sales (cash vs UPI/card),
   online sales delivered, top 3 sellers, top 3 refill suggestions. Queued in the outbox until the WhatsApp provider is
   connected; also shown in Store OS → My money. Switch `engage.daily_summary`.
7. **Return photos:** the customer must add at least one photo (up to 4, 5 MB each) when asking for a return. Photos are
   private; QAPDA staff see them through 10-minute links, and the shop can read its own returns' photos.

**Superseded (27 Nov 2026):** the territory referral share was removed by Param — decision 0028.
