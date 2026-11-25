# 0007 Rate, tier and MRP decisions — Param, 25 Nov 2026 (step 3)

1. **Category beats brand.** PRD 17.2 lists "Brand / category" at one priority. Order used:
   retailer > fee tier > category > brand > global.
2. **Refill margin: 20% minimum, no cap below 100%.** Param: "sometimes even QAPDA can be allowed to burn cash".
   This replaces PRD 17.1 "a margin that would push the refill price below the brand rate is refused". The brand is
   still paid its full rate; when the refill price is below the brand rate, QAPDA pays the difference. Admin sees a
   warning above 50%. The money code (`core/ledger` `refillPrice` and the refill posting) still refuses such refills
   until it is changed in its own reviewed change (CLAUDE.md rule 8).
3. **Purchase limit is always exactly 2 × the fee.** Admin adds and retires tiers (₹10,000 to ₹10,00,000); the limit
   is computed by the database and cannot be edited.
4. **Rate settings cover the refill margin only for now.** Online cut and service charge come with online sales
   (OPEN-QUESTIONS #3).
