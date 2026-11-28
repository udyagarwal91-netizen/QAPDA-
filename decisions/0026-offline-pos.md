# 0026 — POS works offline (27 Nov 2026)

PRD 19.3: "Works offline: sales are queued on the device and synced when the network returns." Migration 0033.
Posts no money (offline bills are cash; shop cash sales post no money).

**Decisions (change with Param if needed).**
1. **Cash only offline.** UPI and card need the payment gateway, so they are hidden while offline.
2. **Price pack:** whenever the selling screen opens online, the phone saves the shop's sellable pieces at QAPDA's price and
   its own products with stock. Offline, scans ring up from it. A pack older than 48 hours is not used (prices / stock may
   have changed) — the shop must go online once in 48 hours to keep billing offline.
3. **Offline bill:** gets a phone reference (OFF-date-code); the customer gets an on-screen receipt; the GST invoice number
   is given when the bill is sent (invoice numbers must stay in order on the server).
4. **Sync:** automatic when the network returns (and on opening the selling screen); a bill sent twice is recorded once.
   The server re-checks every piece. If a piece can no longer be sold (e.g. sold online meanwhile), the bill is not recorded
   and goes to **Admin → Offline bills** for QAPDA to settle with the shop. If the price changed, the bill is recorded at
   today's price and also listed there to check. Bills must be sent within 30 days.
5. **The app opens without internet** (web): the Store OS saves its own files on the device (service worker). The last
   login on that phone is used offline; logging out clears it. The installable app (Expo) gets the same behaviour.
