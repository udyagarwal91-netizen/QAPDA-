# Changelog — catalog

## 0.2.0 — 2026-11-25
- Step 4 (migration 0012): categories (PRD 13.2), product set-up fields, SKU stock, product images, box availability
  in the database, `save_product` (one checked save, replace or merge), `publish_blockers`, `set_product_live`,
  no pack discount (decision 0008). core/catalog: codes, trade types, pieces per box, box value at MRP, boxes available,
  listing checks, CSV bulk reader. Switches `catalog.listing`, `catalog.bulk_upload`.

## 0.1.0 — 2026-11-25
- Migration 0011: products.category and competitor references; MRP approval on SKUs (`mrp_status`, proposed MRP,
  decision, note), product cannot go live with a pending MRP, franchisees see only approved MRPs; refill-margin rules
  (`rate_rules`, `refill_margin`, `set_refill_margin`). core/catalog: margin priority mirror, % entry without floats,
  margin and MRP checks. Decision 0007.

## 0.4.0 — 2026-11-26
- Migration 0018: the shop's own products (`own_items`, `own_stock_moves`, `save_own_item`, `adjust_own_stock`).
  core/catalog: own-item checks, rupees → paise. Decision 0013. Switch `pos.own_products`.

## 0.5.0 — 2026-11-27
- Migration 0028: `catalog.price_rules`, `selling_price` (MRP less the biggest live offer), `set_price_rule`, `stop_price_rule`;
  POS and customer prices use it.

## Quality watch, price suggestion — 2026-11-27
- Migration 0040: `catalog.suggest_online_price`, `answer_price_suggestion`, `pause_own_online` (status `paused`). Decision 0030.

## Campaign opt-in — 2026-11-27
- Migration 0041: `catalog.campaign_optins`, `own_price`, `campaign_optin`, `my_campaigns`; own-goods price at POS and
  online is today's price after opted-in offers. Decision 0031.
