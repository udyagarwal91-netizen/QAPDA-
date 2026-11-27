# core/pos — specification

Shop POS for franchisees (PRD 19.3, 17.1, 20.2). Database: migration 0017. Decision 0012. Switch `pos.sales`.

## Built (26 Nov 2026) — POS core
- **Ring up** (`pos.ring_up`): only a piece the shop holds, received (or past day 30, still on its shelf), not in a bill
  waiting for payment. Price = QAPDA's price (MRP for now), worked out in the database; no price or discount at the counter.
- **Bill** (`pos.create_sale`): 1–200 pieces, each once; optional customer mobile (10-digit Indian mobile → the shop's
  customer list `pos.customers`). Cash completes at once. UPI / card start a gateway payment (`payments.start`) and the
  bill waits; it completes on `payments.capture` (pieces sold, invoice number used, `pos_digital_payment` posted once).
  `pos.cancel_sale` frees a waiting bill.
- **GST invoice** in the shop's name (approved KYC: legal name, GSTIN, address). CGST + SGST from the product's GST %
  inside the price (`pos.gst_split` = core/pos `gstSplit`). Numbers `INV-<FY>-<6 digits>`, gap-free per shop and year.
  Store OS: print, send on WhatsApp.
- **Returns** (`pos.return_pieces`): pieces on a completed bill, once each; back to stock; credit note `CN-<FY>-…`;
  the shop refunds in cash.
- **Today's sales**: bills, cash in the drawer, UPI / card (paid by QAPDA weekly less the gateway fee), after returns.

## Built (26 Nov 2026) — own products (migration 0018, decision 0013)
- A scanned code is a brand piece (10-character serial) or one of the shop's own items (its code or barcode).
- Own items ring up at the shop's price; scanning the same item again adds to its quantity; never more than in stock.
- Bills mix brand pieces and own items; own stock goes down when the bill completes. `pos.return_lines` returns whole
  lines (a brand piece, or all of an own item) with a credit note; own stock goes back up.

## Rules
- Every consignment piece sold must be scanned. A shop sees only its own bills, payments and customers.
- Apps never write `pos.*`, `payments.*` or the ledger; only these functions do.

## Next
Offline billing with ordered sync, Bluetooth receipt printer (installable app), daily
WhatsApp summary.

## Offline billing (migration 0033, decision 0026)
- Online, the selling screen saves a price pack (`pos.offline_pack`): sellable pieces at QAPDA's price + own products.
- Offline (no network, or a call fails): scans ring up from the pack (max 48 h old); cash only; bill queued on the phone
  with reference `OFF-<timestamp>-<code>`.
- Back online: `pos.sync_offline_sale` records each bill once (same reference = same bill) through the normal cash sale,
  giving the GST invoice number. Pieces no longer sellable → `pos.offline_problems` (bill not recorded); price changed →
  recorded at today's price and listed as a problem. QAPDA closes problems with a note.
