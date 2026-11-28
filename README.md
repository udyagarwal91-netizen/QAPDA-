# QAPDA

The franchise operating system for small garment retailers: multi-brand sale-or-return buying,
shop billing (POS), own products, online selling, delivery, and weekly settlement — all money
through the QAPDA account.

Approved documents (20 Nov 2026): **PRD** in `docs/prd/` and **Architecture** in `docs/architecture/`. Start with `docs/README.md`.

## What is built so far (Foundation phase)

| Part | Status | Where |
|---|---|---|
| Repository layout and AI rules | Done | `CLAUDE.md`, folders below |
| Database: identity, catalog, inventory/QR, ledger, audit | Done, tested | `supabase/migrations` |
| Security: each brand and franchisee sees only its own data | Done, tested | `supabase/migrations/0006_row_level_security.sql`, `db/tests/checks.sql` |
| Money rules: price structure, every PRD money event, weekly settlement | Done, tested | `core/ledger` |
| QR serials, 30-day return clock, box packing check | Done, tested | `core/inventory-qr` |
| Stickers and box labels (PDF), offline scans, receive by box, return boxing — behind switches | Done, tested | `core/inventory-qr`, `supabase/migrations/0007_b2b_inventory.sql` |
| Web app frames: Admin and Brand Panel (Next.js, Tailwind, shared UI kit, Supabase client) | Done, builds | `apps/admin`, `apps/brand-panel`, `packages/` |
| Login: phone OTP, authenticator 2FA, roles, KYC registration, team, bank details (step 2) | Done, tested live | `core/auth`, `packages/auth-ui`, migrations 0008–0010 |
| Admin: approvals, MRP approvals, refill-margin settings, fee tiers (step 3) | Done, tested live | `apps/admin`, `core/catalog`, `core/orders`, migration 0011 |
| Brand Panel listing: products, five-tab editor, CSV bulk upload (step 4) | Done, tested live | `apps/brand-panel`, `core/catalog`, migration 0012 |
| Store OS (shop app, Expo — web version) and fee by bank transfer (step 5, part 1) | Done, tested live; money code awaits review | `apps/store-os`, `core/orders`, migration 0013 |
| First B2B order: catalogue, cart (95%–105% of limit), order split by brand, brand and admin order screens (step 5, part 2) | Done, tested live | `apps/store-os`, `core/orders`, migration 0014 |
| Stickers, packing station with QR scanning, box labels, dispatch (step 6) | Done, tested live | `apps/brand-panel`, `core/inventory-qr`, `core/orders`, migration 0015 |
| Receive by box in the shop app (camera scan, missing pieces, boxes not come) (step 7) | Done, tested live | `apps/store-os`, `core/orders`, migration 0016 |
| Shop POS: scan and bill at QAPDA's price, cash / UPI / card (test gateway), GST invoice, returns (step 8) | Done, tested live; money code awaits review | `apps/store-os`, `core/pos`, migration 0017 |
| The shop's own products: own price, stock, labels, sold at the POS with brand goods (step 9) | Done, tested live | `apps/store-os`, `core/catalog`, migration 0018 |
| Shop stock with day-25 alert and monthly stock count (step 10) | Done, tested live | `apps/store-os`, `core/inventory-qr`, migration 0019 |
| Refill: any product within the free limit, refill prices, paid via gateway (test) or balance (step 11) | Done, tested live; money code awaits review | `apps/store-os`, `core/orders`, `core/ledger`, migration 0020 |
| Returns to the brand: replace (credit, no money) and refund on exit; brand inspection (step 12) | Done, tested live; money code awaits review | `apps/store-os`, `apps/brand-panel`, migration 0021 |
| Day-30 close (daily job) and weekly settlement: statements, payouts, dues (step 13) | Done, tested live; money code awaits review | `apps/admin`, `apps/brand-panel`, `apps/store-os`, migration 0022 |
| Online orders: customer web app, shop fulfilment by scan, own boy or QAPDA rider, delivery code, settlement (step 14) | Done, tested live; money code awaits review | `apps/customer`, `apps/store-os`, `core/b2c`, migration 0023 |
| QAPDA decides problems; Admin stock age and audit log; Brand consignment stock (step 15) | Done, tested live | `apps/admin`, `apps/brand-panel`, migration 0024 |
| Customer returns: Try and Buy at the door, returns within 12 hours with reverse pickup, online GST invoice (step 16) | Done, tested live; money code awaits review | `apps/customer`, `apps/store-os`, migration 0025 |
| Tier upgrade with the compulsory upgrade order (step 17) | Done, database-tested | `apps/store-os`, migration 0026 |
| The shop's own products online (cap 25, QAPDA approval, 5% service charge) (step 18) | Done, database-tested; money code awaits review | `apps/customer`, `apps/store-os`, migration 0027 |
| Territories with referral share, QAPDA offers, shop negotiation (step 19) | Done, database-tested; money code awaits review | `apps/admin`, `apps/store-os`, migration 0028 |
| Brand wallet (recharge via gateway), AI listing stand-in, WhatsApp campaigns + outbox, WhatsApp test bot (step 20) | Done, database-tested; money code awaits review | `apps/brand-panel`, `apps/admin`, `apps/customer`, `core/engage`, migration 0029 |
| 5-minute acceptance timer with re-routing, shop decline, refill suggestions, daily WhatsApp summary, return photos (step 21) | Done, database-tested | `apps/store-os`, `apps/admin`, `apps/customer`, migration 0032 |
| Offline cash billing at the POS, synced when the network returns; Store OS opens offline (step 22) | Done, database-tested | `apps/store-os`, `apps/admin`, `core/pos`, migration 0033 |
| Money review fixes; QAPDA pays gateway fees; fee reserve; refill returns; no referral; locked online rates; second payout approval (0034–0039) | Done, database-tested; money code in review | `core/ledger`, migrations 0034–0039 |
| Own goods online: QAPDA price suggestion, customer ratings, quality watch and pause (step 24) | Done, database-tested | `apps/*`, migration 0040 |
| Shops see QAPDA campaigns; own goods opted in or out (step 25) | Done, database-tested | `apps/store-os`, `core/catalog`, migration 0041 |
| Customer picks a nearby store (step 26) | Done, database-tested | `apps/customer`, `core/b2c`, migration 0042 |
| Sponsored placements paid per day from the brand wallet (step 27) | Done, database-tested; money code in review | `apps/brand-panel`, `apps/customer`, `apps/store-os`, `core/engage`, migration 0050 |
| Statements line by line with CSV, 7-day disputes with a hold, daily reconciliation (step 28) | Done, database-tested; money code in review | `apps/*`, `core/ledger`, migration 0060 |
| Real AI model, WhatsApp provider, installable Customer / Fleet apps, maps | Next phases (test stand-ins in place) | `apps/` |

Test results: 139 unit tests and 275 database checks (also run on qapda-qa: `bash db/tests/remote-qa.sh`), all passing. Every printed QR was decoded from a rendered sticker sheet.

## Live test links
- Admin: https://qapda-admin.vercel.app
- Brand Panel: https://qapda-brand-panel.vercel.app
- Store OS (shop app, web version): https://qapda-store-os.vercel.app
- Customer app (and riders at /fleet): https://qapda-customer.vercel.app
- Database: Supabase project `qapda-qa` (Mumbai). See `decisions/0004-qa-environment.md`.

## Folder map

```
apps/        one folder per app: admin and brand-panel frames built; the rest in later phases
packages/    shared app plumbing: ui (screens kit), supabase (database client, public key only), auth-ui (login screens)
supabase/    Supabase CLI layout: config.toml and migrations
core/        shared services: ledger and inventory-qr are built; others are next
db/          local test setup and database checks
specs/       what each module does + plain-English test scripts + changelog
decisions/   why each architecture choice was made
docs/        PRD, architecture, design references
```

## Running the checks (for whoever runs the build)

```
pnpm install
pnpm test        # money and QR rules
pnpm db:test     # database security and ledger rules (needs Postgres 16 installed)
pnpm build       # build the web apps
pnpm dev:admin   # run Admin on http://localhost:3001 (Brand Panel: pnpm dev:brand, port 3002)
```

## Going live
Everything that needs no outside account is built and merged. What Param connects next (Razorpay, WhatsApp provider,
AI model, maps, Expo, domain, production database) and the business inputs still owed: `docs/go-live/README.md`.

## Next phase

See `specs/platform/BUILD-PLAN.md`. The next slice needs the accounts listed there.
