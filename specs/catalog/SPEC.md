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

## Built (26 Nov 2026) — the shop's own products (migration 0018, decision 0013)
- `catalog.own_items` (one sellable variant of an own product: code, colour, size, the shop's price, optional MRP,
  stock) and `catalog.own_stock_moves` (every change). `save_own_item` (owner), `adjust_own_stock` (owner or cashier),
  `own_item_for_sale` and `move_own_stock` for the POS. core/catalog: `ownItemProblems`, `rupeesToPaise`, client.

## Built in step 4 (25 Nov 2026) — decision 0008
- **Save**: `catalog.save_product(prod, mode)` — Brand Owner or Catalog Manager of an approved brand. Checks name, codes
  (unique in the brand), MRP and rate (rate ≤ 50% of MRP), category, stock; calculates pieces per box; new or changed MRP →
  `pending` for QAPDA; a live product with a pending MRP returns to draft. `replace` (editor) or `merge` (bulk upload).
- **Publish**: `catalog.publish_blockers(id)` lists, in plain words, what stops going live (brand approved, HSN, GST,
  category, an image, SKUs, MRPs approved and none rejected, a selling unit, every unit can fill one box);
  `catalog.set_product_live(id, true|false)`.
- **Boxes available**: `catalog.unit_boxes_available(unit)` — same rules as `core/catalog` `boxesAvailable` (decision 0008).
- **No pack discount** (decision 0008). **Categories** (PRD 13.2) set returnable / Try and Buy automatically.
- **Bulk**: CSV template (one row per SKU), checked row by row in the browser, saved product by product (500-row progress
  steps); rows with problems are listed with their spreadsheet row number and can be downloaded. Excel later.
- Not yet: AI listing (AI phase), image zip upload, background jobs (Inngest account).
