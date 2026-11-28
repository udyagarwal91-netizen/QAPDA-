# apps/brand-panel — specification (B2B core slice)

Next.js web app for brands. Sources: PRD 14 (Brand Panel), 15 (listing), 16 (packing and QR). Screen model:
`docs/reference/product-creation-admin.html` — follow its five tabs and its "nothing typed twice" rule.

## Screens in this slice
1. **Register & KYC** — brand details, GST/PAN/bank, documents; status page while pending.
2. **Team** — invite users by phone, assign roles (PRD 14.2), see active sessions.
3. **Products** — list with status (draft / MRP pending / live), search, filter by collection and tag.
4. **Create / edit product** — five tabs as in the reference screen: Setup · Images · SKUs · Selling units · Buyer view.
   Live side panel shows SKU count, packs, stock and the buyer preview.
5. **Bulk upload** — template download, upload, progress, row-level error report.
6. **Orders** — sub-orders to pack, by date; open one to pack.
7. **Packing station** — start box → scan pieces (phone camera or USB/Bluetooth scanner) → live short / over / wrong list →
   seal → print box label. Works offline; syncs scans in order.
8. **Stickers** — choose SKU and quantity → download print-ready PDF of MRP + piece QR stickers; reprint voids the old serial.
9. **Consignment stock** — pieces, value and age at each franchisee; pieces passing day 30; amounts due.
10. **Settlements** — weekly statements (read-only), linked to piece serials.

## Rules
- A brand sees only its own data (database-enforced).
- Brand rate field refuses more than 50% of MRP; MRP shows "awaiting QAPDA approval" until approved.
- Every screen works on a 1280-pixel laptop and is usable on a phone for packing.
- Catalog manager cannot see settlements; packing role sees only Orders, Packing and Stickers.

## Built (25 Nov 2026)
Screens 1–5 of this slice are built: Register & KYC, Team (+ Bank details, My account) in step 2; Products,
Create / edit product (five tabs), Bulk upload in step 4. Screens 6–10 (Orders, Packing station, Stickers screen,
Consignment stock, Settlements) come with the order flow. Test scripts: `specs/auth/tests`, `specs/catalog/tests`.

## Built (26 Nov 2026)
Screens 6–8: Orders (to pack, pick list), Packing station (scan by camera or scanner, live short / over / wrong list,
seal only when exact, box label PDF, dispatch), Stickers (roll or A4 PDF, void). Offline packing is not built yet — the
packing station needs internet to seal. Test script: `specs/inventory-qr/tests/plain-english.md` (23–32).
