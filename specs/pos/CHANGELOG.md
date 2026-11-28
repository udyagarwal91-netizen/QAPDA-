# Changelog — pos

## 0.1.0 — 2026-11-26
- POS core: ring up at QAPDA's price, bills by cash / UPI / card (gateway), GST invoice numbering, customer list, returns
  with credit notes. core/pos: `gstSplit`, `financialYear`, `rupeesInWords`, client. Migration 0017. Decision 0012.

## 0.2.0 — 2026-11-26
- Own products on the bill (quantity lines, the shop's price and GST), `pos.return_lines`. Migration 0018. Decision 0013.

## Offline billing — 2026-11-27
- Migration 0033: `pos.offline_pack`, `pos.sync_offline_sale` (once per reference), `pos.offline_problems`,
  `pos.resolve_offline_problem`. Store OS sells cash offline from a saved price pack and sends bills when back online;
  the web app opens offline. Admin → Offline bills. Switch `pos.offline`. Decision 0026.
