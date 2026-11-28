# QAPDA — rules for every AI coding session

Read this file first, every session. The owner (Param) is not a programmer: he reviews
behaviour and money, not code. These rules keep the platform safe to change by prompt.

## What QAPDA is
A franchise operating system for small garment retailers. Brands list products (Brand Panel),
franchisees buy on sale-or-return against a franchisee fee, sell in their shop (Store OS POS)
and online (Customer app, WhatsApp), and deliver with their own boy or the QAPDA fleet.
All money flows through the QAPDA account. Full rules: the QAPDA PRD v2 and the
Architecture (both approved 20 Nov 2026). Module specs live in `specs/`.

## Read first, every session
1. `docs/README.md` — which document wins when they disagree
2. `docs/prd/QAPDA_PRD_v2.md` — the sections for the module you are changing
3. `docs/architecture/ARCHITECTURE.md` — stack and structure (do not change the stack without Param)
4. `specs/<module>/SPEC.md` and `specs/platform/BUILD-PLAN.md`
5. `docs/reference/product-creation-admin.html` — model for the Brand Panel listing screens

## Layout
- `apps/<app>`   — one folder per app (brand-panel, store-os, customer, fleet, admin, whatsapp-bot)
- `packages/<name>` — shared app plumbing, not business logic: `ui` (shared screens kit), `supabase` (login-aware database client, public key only), `auth-ui` (login screens)
- `core/<module>` — shared services (auth, catalog, inventory-qr, orders, routing, ledger, payments, notify, ai-gateway)
- `supabase/migrations` — numbered SQL migrations; `db/tests` — database checks (row-level security etc.)
- `specs/<module or app>/SPEC.md` — what it does; `tests/` plain-English test scripts; `CHANGELOG.md`
- `decisions/` — one short note per architecture decision
- `docs/` — PRD, architecture, design references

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

## Key business rules (from the PRD and Param's 20 Nov 2026 clarification — do not change without Param)
- Franchisee fee F → goods worth 2F at MRP. Tiers double the limit (₹20K→₹40K, ₹50K→₹1L, ₹1L→₹2L); always exactly 2×.
- Brand rate ≤ 50% of MRP, paid to the brand at day 30 for pieces not returned — first stock out of the fee.
- Refill: retailer pays MRP minus his refill margin (configurable, default 40%, min 20%, no maximum — above the brand-rate
  floor QAPDA pays the difference, decision 0007). QAPDA keeps refill price − brand rate (negative = QAPDA funds it).
  The retailer's margin is earned only on refill. Most specific margin wins: retailer > fee tier > category > brand > global.
- Replace: slow for fast within the limit, within 30 days. Refund: half the MRP of goods returned within 30 days (all → full fee).
- Online sales: QAPDA collects, keeps an agreed configurable cut (service charge on own goods), pays the balance weekly.
- QAPDA pays every payment-gateway fee (online, POS UPI/card, refills, dues, wallet top-ups) out of its own margin (Param, 27 Nov 2026; decision 0027).
  The fee booked is Razorpay's real fee per payment (GST part kept apart). Razorpay money that cannot be matched to an open
  payment is refunded in full automatically; customer refunds go back through Razorpay. Production refuses test keys (decision 0042).
- On goods bought from QAPDA, QAPDA fixes MRP, selling price, discounts and the retailer's margin — online and in the shop.
  The POS must show QAPDA's price and must not allow the retailer to change or discount it.
- The retailer controls price only on his own products (online and in his shop).
- Shop cash sales post no money; every brand piece sold must still be scanned (stock).
- Only QR-intact pieces within 30 days of receipt can be returned.
- The fee is reserved for the brand cost of fee-funded pieces until their 30 days pass; refunds and due recovery use only the free part; the fee never goes negative. Refill pieces returned on exit refund the refill price paid; a replacement piece or unused replace credit gives back only fee (decision 0034). No territory referral share (decision 0028). Unspent Replace credit keeps its fee reserved until the replacement is ordered; released on exit (decision 0035). Payouts above the threshold need a second staff member; no cap on the threshold (decision 0034). Once a Refund box is on its way, Replace is closed (decision 0038). A disputed due does not block Refill; 3 days to pay restart after QAPDA decides (decision 0040).
- Freight: B2B forward QAPDA; B2B and B2C reverse franchisee; B2C forward customer delivery fee by price slab.

## Commands
- `pnpm install` — install
- `pnpm test` — all unit tests
- `pnpm db:test` — apply migrations to a throwaway local Postgres and run the security checks
- `bash db/tests/remote-qa.sh` — run the same checks on the qapda-qa database inside a rolled-back transaction
- `pnpm build` — build every web app; `pnpm dev:admin` (port 3001), `pnpm dev:brand` (port 3002) — run one locally
- `pnpm typecheck` — type-check core, packages and apps
