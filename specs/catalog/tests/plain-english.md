# Product listing — plain-English test script (step 4, for Param)

Brand Panel https://qapda-brand-panel.vercel.app, log in as the Demo Brand owner **90000 00002** (code 246810 +
authenticator). QAPDA Admin: https://qapda-admin.vercel.app with **90000 00001**.

## Products list
1. Products shows every product with its state: Draft, MRP awaiting QAPDA, MRP rejected, Live. Search by name or code;
   filter by collection or tag.

## New product (five tabs)
2. **Setup**: name "Polo Tee", category Topwear (Try and Buy can be offered; Innerwear shows "Non-returnable").
   Sizes S M L, colours White and Navy. Choose Initials / Short words / Custom — the code preview changes (e.g.
   POL-TEE-WHT-S). HSN 6109, GST 5.
3. **SKUs**: per colour, MRP, your rate and stock per size. A rate above half the MRP is flagged at once
   (e.g. "Max ₹299.50"). "Copy White MRP and rates to all colours" fills Navy. "Size band uplift" adds an amount from a
   size upward. Stock and stock value at MRP update live. Add competitor prices for QAPDA's MRP check.
4. **Selling units**: add a box; choose who decides colours and sizes (12 box types, e.g. Solid pack SP, Assorted pack
   AP). Pieces per box, value at MRP and "boxes can ship from current stock" are calculated — never typed. No pack discount.
5. **Buyer view**: what a franchisee sees. "Try Add to order" without choosing a colour → "Choose a colour"; for
   "buyer splits a total" you must allocate exactly the pieces. Shows the box value at MRP and the refill price at the
   default 40% margin.
6. **Images**: upload; tag each image to a colour; first is the primary; colours without an image are listed.
7. Save → "MRPs are with QAPDA". "Go live" stays disabled and lists why (MRPs waiting, no image, a box stock cannot fill).

## Approval and going live
8. In Admin → MRP approvals the product appears with your competitor prices. Approve (or change / reject).
9. Back in the Brand Panel, "Go live" works → "Live". Franchisees can now see it.
10. Change one MRP and save → that SKU goes back to QAPDA and the product leaves the catalogue until approved.

## Bulk upload
11. Download the template, fill rows (one per SKU), save as CSV, upload. Good rows are saved as drafts; rows with a
    problem are listed with their row number (e.g. "Row 5: Unknown category Shoes", "Row 4: rate more than 50% of MRP").
    Fix and upload again — saved rows are updated, not duplicated.

## Who can do what
12. Packing, Accounts and Returns Desk users do not see Products or Bulk upload. Brand B never sees Brand A's products.
13. A brand waiting for KYC approval cannot list products yet.
