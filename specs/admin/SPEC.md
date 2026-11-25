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

## Built (25 Nov 2026)
| Screen | Status | Rules in the database (migration) |
|---|---|---|
| Login with 2FA | Done (step 2) | 0008 |
| Approvals queue | Done (step 3) | `identity.decide_kyc` — Admin or Ops; note required to reject (0008) |
| MRP approvals | Done (step 3) | `catalog.decide_mrp` — brand rate ≤ 50% of the final MRP; brand change → pending again; not live / not visible to franchisees until approved (0011) |
| Rate settings | Done (step 3), refill margin only (decision 0007) | `catalog.set_refill_margin`, `catalog.refill_margin` — retailer > tier > category > brand > global; 20%–100%; never edited, every change audited with the old value (0011) |
| Tiers | Done (step 3) | `franchise.add_fee_tier`, `retire_fee_tier` — ₹10,000–₹10,00,000, limit 2 × fee (0011) |
| Orders & discrepancies, Stock age, Settlement runs, Audit log | Later | |

Switches: `admin.approvals`, `admin.mrp_approvals`, `admin.rate_settings`, `admin.tiers` (on in qapda-qa only).
Plain-English tests: `specs/admin/tests/plain-english.md`.
