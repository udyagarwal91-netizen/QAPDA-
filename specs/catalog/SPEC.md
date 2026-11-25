# core/catalog — specification (B2B core slice)

Sources: PRD 15 (listing and master SKU), 17 (pricing), 14.1 (MRP audit). Screen model: `docs/reference/product-creation-admin.html`.

## Hierarchy (tables exist in `supabase/migrations/0002_catalog.sql`)
- **Product (master SKU / style):** name, brand / sub-brand, collection, tags, HSN, GST %, images, description,
  returnable flag, Try and Buy flag, status draft → live → archived.
- **SKU (child):** one colour × one size. Code, MRP, brand rate, stock. Every piece QR maps to exactly one child SKU.
  A mixed-colour box carries a separate child SKU for every colour.
- **Selling unit (box):** colour rule × size rule (12 trade types below), pieces per box, pack discount, pack image.
  Box price and availability are **always calculated** from the SKU grid, never typed.

| Colour rule ↓ / Size rule → | Brand locks ratio | Buyer splits a total | Any size, MOQ |
|---|---|---|---|
| Buyer picks one | SP | SO | SL |
| Brand locks set | AP | AO | AL |
| Buyer picks several (min N) | BP | BO | BL |
| No colour | SS | SZ | LS |

## Rules
- SKU code auto-built from the product name (Initials / Short words / Custom), optional brand prefix,
  `BASE-COLOUR-SIZE`; editable; duplicates within a brand refused.
- **Brand rate ≤ 50% of MRP** (database constraint already in place).
- **MRP on goods sold through QAPDA is set by QAPDA** after the brand audit. A brand-entered MRP stays `pending_mrp`
  until a QAPDA admin approves it; a product cannot go live with an unapproved MRP.
- HSN and GST required before live. At least one image; a colour with no image is flagged and falls back to the primary.
- A selling unit cannot go live if current stock cannot fill one box.
- Non-returnable categories (innerwear, accessories — PRD 13.2) auto-set returnable = false, Try and Buy = false.
- Size-band uplift (e.g. 2XL and above + ₹12) and "copy rates to all colours" are editing helpers only.
- Franchisees see only live brand products (row-level security already in place); brands never see other brands' products.

## Bulk listing (this slice: Excel/CSV only; AI comes later)
- One row per child SKU; product columns repeated. Background job, 500 rows per chunk, validation report per row;
  good rows saved, bad rows wait for fixes.

## Needs a new migration
- `catalog.skus.mrp_status` (`pending`, `approved`) + approver and date; `catalog.images` (product, colour tag, order, storage path).

## Built in step 3 (25 Nov 2026)
- MRP approval as above (`catalog.decide_mrp`, migration 0011); `products.category`, `products.competitor_refs`.
- Refill-margin rules live in the catalog schema (Architecture: "price rules"): retailer > fee tier > category > brand >
  global; 20% minimum, up to 100% (decision 0007); never edited; resolved by `catalog.refill_margin(...)` and stored
  on each order when placed.
