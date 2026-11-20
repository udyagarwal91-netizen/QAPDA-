# apps/admin — specification (Foundation + B2B core slices)

Next.js web app for QAPDA staff. Sources: PRD 8 (Admin Super Panel), 14.1 (brand audit), 17 (pricing), 20 (settlement).

## Screens in these slices
1. **Login** with mandatory 2FA.
2. **Approvals queue** — brands and franchisees awaiting KYC approval; approve / reject with note.
3. **MRP approvals** — brand-proposed MRPs with competitor reference fields; approve, change, or reject.
4. **Rate settings** — refill margin (global, brand/category, tier, retailer) and online cut, with priority shown;
   every change logged and locked onto new orders only.
5. **Tiers** — fee tiers and limits (2× fee by default).
6. **Orders & discrepancies** — all B2B orders; missing boxes, wrong-retailer scans, disputes (decide within 7 days).
7. **Stock age** — pieces approaching day 30 by franchisee and brand.
8. **Settlement runs** — weekly plan (payouts, dues), second approval above threshold, lock run.
9. **Audit log** — read-only.

## Rules
- QAPDA staff see all organisations; every view of KYC documents and every approval is written to the audit log.
- No admin screen may edit or delete a ledger entry; corrections are reversing entries with a reason.
