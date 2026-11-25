# Changelog — catalog

## 0.1.0 — 2026-11-25
- Migration 0011: products.category and competitor references; MRP approval on SKUs (`mrp_status`, proposed MRP,
  decision, note), product cannot go live with a pending MRP, franchisees see only approved MRPs; refill-margin rules
  (`rate_rules`, `refill_margin`, `set_refill_margin`). core/catalog: margin priority mirror, % entry without floats,
  margin and MRP checks. Decision 0007.
