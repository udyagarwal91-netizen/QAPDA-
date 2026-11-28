# core/inventory-qr — specification

Implements PRD Section 16 (box and piece QR) and the 30-day window in Sections 18 and 19.5.

## Serials
- 10 characters: 9 random + 1 check character (Luhn mod 32), from `23456789ABCDEFGHJKLMNPQRSTUVWXYZ` (no 0, O, 1, I).
- Every single-character typo is caught; over 95% of adjacent swaps are caught.
- Piece QR = `https://q.qapda.in/p/<serial>`; box QR = `https://q.qapda.in/b/<serial>`.
- Serials are issued to brands in blocks before sticker printing; the database primary key also prevents collisions.
- A serial is never reused; a reprint voids the old serial.

## 30-day window
- Clock starts when the retailer receives the piece (`received_at`).
- Return or Replace allowed only while fewer than 30 full days have passed, with the QR intact, by the holding retailer.
- Day 25: alert. Day 30: piece closes and is settled to the brand (`pieceDay30Close` in core/ledger).

## Packing
- A box closes only when the scanned pieces exactly match the order line: no short, over, wrong-SKU or duplicate scans.

## Stickers and box labels (`src/stickers.ts`) — switches `inventory.qr_stickers`, `inventory.box_labels`
- Piece sticker: QR (piece link), "MRP Rs. 1,29,999", "(Incl. of all taxes)", SKU code, colour and size,
  and the serial printed as two groups of five ("ABCDE FGHJK") — typed back, the space is ignored.
- The standard PDF fonts have no ₹ sign, so stickers print "Rs.". QR codes are vector, error correction M.
- Default: 50 × 25 mm thermal roll (docs/OPEN-QUESTIONS.md #1, until Param fixes the one standard for all brands, PRD 16.1).
  An A4 sheet of 24 (63.5 × 33.9 mm) is also available; any other sheet can be added as a layout.
- The PDF is rendered by a background job (Architecture: Inngest) and stored in Supabase Storage — wiring comes with the Brand Panel.
- A print run is refused before printing if a serial is invalid or repeated, MRP is not whole paise or is zero,
  or the SKU code is missing.
- Box label (100 × 150 mm, PRD 16.2): box QR, "BOX 2 OF 5", printed serial, order, piece count, brand, retailer,
  address and the list of every piece serial inside; a long list continues on extra pages for that box.

## Offline scan queue (`src/scan-queue.ts`) — switch `inventory.offline_scan_queue`
- Every scan is saved on the phone first with its own id and the time it happened; it survives an app restart.
- The phone refuses only an unreadable code, or the same piece scanned twice in a row for the same action.
  Whether a scan is allowed is decided by the server.
- When online, scans are sent oldest first in batches of 200. A failed send leaves them pending for the next try.
  Rejected scans stay on the phone with the reason so the user can see them. Synced scans are cleared after 7 days.
- The database stores each (phone, scan id) once, so a re-sent batch is never counted twice. The server applies
  scans in the order they happened (`orderForApply`).

## Receive by box (`src/receive.ts`) — switch `inventory.receive_by_box`
- The retailer scans the box QR once: every piece in it is received and its 30-day clock starts now.
- Refused if the box is addressed to another retailer (brand and admin alerted, PRD 16.7), not yet dispatched,
  already received, or a return box.
- Pieces he reports missing are not received (no clock, not his stock) and are a discrepancy to admin and the brand;
  admin decides within 7 days (specs/admin).
- A piece listed in the box but not in transit (e.g. voided) is set aside, not received, and also raised as a discrepancy.
- A box missing from a multi-box order is a discrepancy to admin and the brand (`boxesNotReceived`, PRD 16.3).
- Spot check: scanning pieces from the box flags any that belong to another box.

## Return boxing (`src/return-box.ts`) — switch `inventory.return_boxing`
- Each piece scanned into a return box is checked with the single-piece return rule (his own piece, in stock,
  QR intact, under 30 full days at the moment of scanning).
- The box can be sealed only when every scanned piece is accepted and none is scanned twice.
- Another retailer's piece is refused, logged and flagged to admin (PRD 16.7).
- The piece QR is the truth, the box is a container (PRD 16.5): pieces from several original boxes and several
  brands may share one return box (docs/OPEN-QUESTIONS.md #2, default yes); the result counts them per brand.
  The return box gets a new serial; the original box is closed as `emptied` (the PRD's "Unpacked").
- At the other end the box is inspected: missing, extra and damaged-QR pieces are listed.

## Database (migration 0007)
- `inventory.boxes.addressed_to`: the receiver sees an incoming box before any piece in it is his.
- `inventory.scan_events.client_scan_id`: unique per phone.
- `config.feature_switches` + `config.switch_on(key)`: all switches start off; a row for one organisation
  turns a feature on for a pilot. Only QAPDA (service role) can change them.

## Database (migration 0015) — stickers and packing
- `inventory.serial_valid` — the same check letter rule as `src/serial.ts`, in the database.
- `inventory.issue_pieces(sku, serials)` — brand owner or packing role; MRP must be approved; 1–2000 per run; each serial once.
  The browser makes the serials (`issueStickers`), the database checks and records them. `inventory.void_piece` voids a
  reprinted or damaged sticker; a voided piece is refused everywhere.
- `inventory.pack_box` — box contents must equal the order line exactly (missing, extra, wrong SKU, scanned twice, voided,
  another brand's piece are refused); `unpack_boxes`, `dispatch_boxes`.
- Brand Panel: Stickers screen (50 × 25 mm roll or A4) and packing station (phone camera or USB scanner; a piece held in
  front of the camera counts once).

## Database (migration 0016) — receive by box
- `inventory.receive_box(box, shop, missing)` — dispatched pieces not reported missing become `received`, holder = shop,
  `received_at` = now (30-day clock); box `received`; one accepted scan for the box and a rejected scan per missing piece.
- `inventory.box_contents`, `box_status`, `box_received`, `log_box_refused` — for the orders module, which never reads
  inventory tables. `catalog.sku_label` gives product, colour, size for the shop's screen.
- The sticker and box label PDFs load their PDF and QR libraries only when a PDF is made.

## Database (migration 0019) — shop stock and stock count (decision 0014)
- `inventory.shop_stock(shop)`: brand pieces on the shelf (received / closed) with brand, product, MRP and receipt date.
- `inventory.audits`, `audit_scans`; `start_audit` (one open per shop), `audit_scan` (own in-stock pieces once; others
  refused and logged), `audit_missing`, `finish_audit` (owner: not counted → `sold`, logged as 'audit'), `abandon_audit`.
- core: `returnWindow` (open / closing from day 25 / closed from day 30), `auditDue` (monthly), client calls.

## Open questions
See `docs/OPEN-QUESTIONS.md` #1 (sticker standard) and #2 (mixed return boxes); built on the defaults listed there.
