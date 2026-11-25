# 0008 Listing decisions — Param, 25 Nov 2026 (step 4)

1. **No pack (box) discount for now.** PRD 15.3 "box price minus pack discount" conflicts with PRD 17 (QAPDA fixes all
   prices; the brand rate is never cut). Box value = sum of child-SKU MRPs; the brand always gets its full rate; QAPDA
   sets offers. The database refuses any pack discount (`selling_units.discount_bps = 0`).
2. **Bulk upload: CSV now, Excel (.xlsx) later.** Brands open the CSV template in Excel and save as CSV.

Choices made while building (no business rule changed):
- The SKU grid has two money columns, **MRP** (brand proposes, QAPDA approves — PRD 14.1, 17.3) and **brand rate**
  (≤ 50% of MRP). The reference screen's single "rate" column is the brand rate.
- **Boxes available** per box type (same in screen and database, `catalog.unit_boxes_available`):
  buyer picks one colour → sum over colours; brand locks the set → the weakest colour in the set; buyer picks N colours →
  all colours' boxes ÷ N; any size (MOQ) → all stock ÷ MOQ.
- **Categories** come from PRD 13.2 and are kept by QAPDA. Innerwear and Accessories are non-returnable with Try and Buy
  off. Infants clothing is non-returnable by default (PRD: accepted only for manufacturing defects, at QAPDA's discretion).
- Changing an approved MRP sends that SKU back to QAPDA and takes a live product off the catalogue until approved.
- Product images are in a public bucket (catalogue photos); only the brand's listing roles can upload into its folder.
