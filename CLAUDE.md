# QAPDA — rules for every AI coding session

Read this file first, every session. The owner (Param) is not a programmer: he reviews
behaviour and money, not code. These rules keep the platform safe to change by prompt.

## What QAPDA is
A franchise operating system for small garment retailers. Brands list products (Brand Panel),
franchisees buy on sale-or-return against a franchisee fee, sell in their shop (Store OS POS)
and online (Customer app, WhatsApp), and deliver with their own boy or the QAPDA fleet.
All money flows through the QAPDA account. Full rules: the QAPDA PRD v2 and the
Architecture Proposal (both approved 20 Nov 2026). Module specs live in `specs/`.

## Layout
- `apps/<app>`   — one folder per app (brand-panel, store-os, customer, fleet, admin, whatsapp-bot)
- `core/<module>` — shared services (auth, catalog, inventory-qr, orders, routing, ledger, payments, notify, ai-gateway)
- `db/migrations` — numbered SQL migrations; `db/tests` — database checks (row-level security etc.)
- `specs/<module or app>/SPEC.md` — what it does; `tests/` plain-English test scripts; `CHANGELOG.md`
- `decisions/` — one short note per architecture decision

## Hard rules
1. **Walls between modules.** An app imports a core module only from its `index.ts`. Never import
   another app. Never read or write another module's database tables directly.
2. **Spec, changelog and tests change with the code.** A change to a module updates its
   `specs/<module>/SPEC.md`, `CHANGELOG.md` and tests in the same branch.
3. **Money is integers in paise.** Never floats, never rupees with decimals. Use `core/ledger` money helpers.
4. **The ledger is append-only.** Never update or delete a journal entry. Fix mistakes with a
   reversing entry. Every entry must balance (debits = credits) — the database enforces this.
5. **Isolation lives in the database.** Every business table has `org_id` and row-level security.
   Never use the service key in app or browser code.
6. **Migrations are additive and backward compatible.** New numbered file; never edit an applied one.
7. **New features ship behind a feature switch.**
8. **Money code (`core/ledger`, `core/payments`) needs a separate fresh review session before merge.**
9. **Business rules come from the PRD.** If the PRD is unclear, stop and ask Param — do not invent a rule.

## Key business rules (from the PRD — do not change without Param)
- Brand rate ≤ 50% of MRP. QAPDA margin = 10% of MRP (default, overridable). Refill rate = brand rate + QAPDA margin.
- Retailer margin on brand goods never below 20% of MRP after QAPDA discounts; the retailer may give more away by choice.
- Brand rate is never reduced by any discount.
- Franchisee fee gives 2× MRP purchase power. Returns, Replace and Refund only within 30 days of receipt (piece QR age), QR intact.
- Brand is paid its full rate for every piece not returned by day 30.
- Refund = half the MRP of goods returned.
- B2B forward freight: QAPDA. B2B and B2C reverse: franchisee. B2C forward: customer delivery fee by price slab.
- Weekly settlement; negative franchisee balance → pay in 3 days, else recover from fee and block Refill.

## Commands
- `pnpm install` — install
- `pnpm test` — all unit tests
- `pnpm db:test` — apply migrations to a throwaway local Postgres and run the security checks
