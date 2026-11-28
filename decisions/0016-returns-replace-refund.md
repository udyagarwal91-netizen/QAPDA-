# 0016 — Returns to the brand: Replace and Refund (27 Nov 2026)

PRD 18.2: Replace = slow pieces (within 30 days, QR intact) for fast sellers of equal value, no money, reverse freight by
the franchisee. Refund = exit within 30 days, half the MRP of goods returned. PRD 16.5: return boxes, new box QR, the brand
inspects; another retailer's piece is refused.

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **One return box per brand** (simplest for couriers; reverses OPEN-QUESTIONS #2's mixed-box default).
2. **Only the owner** packs and sends returns (they move stock and cost freight).
3. **Value counted is what the brand finds in the box.** Replace credit = MRP of pieces found; exit refund = half of that,
   never more than the fee still held; pieces missing are raised to QAPDA (decide later) and stay out of everyone's stock.
4. **Replace orders** use the same catalogue and box rules, must fit the replace credit and the free limit, and move no money.
5. **Reverse freight** is a flat charge per return box set by QAPDA (Admin → Payments, ₹0 until set), debited to the
   shop's balance when the box is sent. Real courier rates come with the logistics integration.
6. Returned pieces go back into the brand's stock (status printed, catalog stock +1) to be packed again.
7. Exit (leaving the programme) here covers the goods and the refund; closing the shop's account is done by QAPDA staff.
