# Changelog — inventory-qr

## 0.2.1 — 2026-11-20
- Checked against PRD v2 Section 16 now in `docs/`: box label lists every piece serial (continues on extra pages);
  default sticker is 50 × 25 mm thermal (OPEN-QUESTIONS #1); wrong-retailer box alerts brand and admin; missing or
  voided pieces at receipt are raised to admin and brand; `boxesNotReceived` for multi-box orders; another retailer's
  piece in a return box is flagged to admin.

## 0.2.0 — 2026-11-20
- B2B core slice: piece sticker and box label PDFs, offline scan queue, receive by box, return boxing.
- Migration 0007: boxes addressed to a receiver, one copy per offline scan, feature switches (all off).
- All new features are behind switches in `config.feature_switches`.

## 0.1.0 — 2026-11-20
- First version (Foundation phase). See SPEC.md.

## 0.3.0 — 2026-11-26
- Migration 0015: piece stickers recorded in the database (`issue_pieces`, `void_piece`, `serial_valid`), exact box packing
  (`pack_box`), unpack and dispatch. Serials made with the browser's secure random. Client: `issueStickers`, `voidPiece`.

## 0.4.0 — 2026-11-26
- Migration 0016: receive a box at the shop (`receive_box`), contents and status helpers, refused box scans logged.
- PDF and QR libraries load only when a PDF is made (fixes the shop app failing to load them; smaller download).

## 0.5.0 — 2026-11-26
- `shopLabelPdf`: price labels for a shop's own products (QR of the product code, price, name, code), roll or A4.

## 0.6.0 — 2026-11-26
- Migration 0019: shop stock view and stock count (pieces not found are treated as sold). `returnWindow`, `auditDue`.
  Decision 0014. Switches `inventory.stock_view`, `inventory.stock_audit`.

## 0.7.0 — 2026-11-27
- Migration 0024: decision piece moves (to shop, to brand, write off); `consignment` (brand) and `stock_age` (QAPDA).
