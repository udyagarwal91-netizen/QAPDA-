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
- Layouts: A4 sheet of 24 (63.5 × 33.9 mm) or thermal roll 50 × 25 mm; any other sheet can be added as a layout.
- A print run is refused before printing if a serial is invalid or repeated, MRP is not whole paise or is zero,
  or the SKU code is missing.
- Box label (100 × 150 mm): box QR, "BOX 2 OF 5", printed serial, order, piece count, from, to and address.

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
- Refused if the box is addressed to another retailer, not yet dispatched, already received, or a return box.
- Pieces he reports missing are not received (no clock, not his stock) and go to QAPDA operations as a shortage.
- A piece listed in the box but not in transit (e.g. voided) is set aside, not received.
- Spot check: scanning pieces from the box flags any that belong to another box.

## Return boxing (`src/return-box.ts`) — switch `inventory.return_boxing`
- Each piece scanned into a return box is checked with the single-piece return rule (his own piece, in stock,
  QR intact, under 30 full days at the moment of scanning).
- The box can be sealed only when every scanned piece is accepted and none is scanned twice. Pieces from
  several brands may share a box; the result counts them per brand.
- At the other end the box is inspected: missing, extra and damaged-QR pieces are listed.

## Database (migration 0007)
- `inventory.boxes.addressed_to`: the receiver sees an incoming box before any piece in it is his.
- `inventory.scan_events.client_scan_id`: unique per phone.
- `config.feature_switches` + `config.switch_on(key)`: all switches start off; a row for one organisation
  turns a feature on for a pilot. Only QAPDA (service role) can change them.

## Open questions for Param (not built until answered)
1. Missing pieces at receipt: who bears them (brand or QAPDA fleet) and how is the brand's day-30 payment adjusted?
2. Return boxes with several brands: does the box go to QAPDA's warehouse to be split, or must each brand get its own box?
3. Sticker size: which label stock and printer will brands use? (A4 24-up and 50 × 25 mm roll are ready.)
