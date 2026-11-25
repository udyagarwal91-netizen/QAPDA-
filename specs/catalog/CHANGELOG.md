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
