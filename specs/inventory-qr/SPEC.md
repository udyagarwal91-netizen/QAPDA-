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

## Next (B2B core slice)
- Sticker PDF generator (MRP + QR + printed serial), offline scan queue, box master QR labels,
  receive-by-box flow, re-boxing on return.
