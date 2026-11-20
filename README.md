# QAPDA

The franchise operating system for small garment retailers: multi-brand sale-or-return buying,
shop billing (POS), own products, online selling, delivery, and weekly settlement — all money
through the QAPDA account.

Approved documents (20 Nov 2026): **PRD** in `docs/prd/` and **Architecture** in `docs/architecture/`. Start with `docs/README.md`.

## What is built so far (Foundation phase)

| Part | Status | Where |
|---|---|---|
| Repository layout and AI rules | Done | `CLAUDE.md`, folders below |
| Database: identity, catalog, inventory/QR, ledger, audit | Done, tested | `db/migrations` |
| Security: each brand and franchisee sees only its own data | Done, tested | `db/migrations/0006_row_level_security.sql`, `db/tests/checks.sql` |
| Money rules: price structure, every PRD money event, weekly settlement | Done, tested | `core/ledger` |
| QR serials, 30-day return clock, box packing check | Done, tested | `core/inventory-qr` |
| Stickers and box labels (PDF), offline scans, receive by box, return boxing — behind switches | Done, tested | `core/inventory-qr`, `db/migrations/0007_b2b_inventory.sql` |
| Apps (Brand Panel, Store OS, Customer, Fleet, Admin, WhatsApp) | Next phases | `apps/` |

Test results: 60 unit tests and 17 database checks, all passing. Every printed QR was decoded from a rendered sticker sheet.

## Folder map

```
apps/        one folder per app (built in the next phases)
core/        shared services: ledger and inventory-qr are built; others are next
db/          migrations, local test setup, database checks
specs/       what each module does + plain-English test scripts + changelog
decisions/   why each architecture choice was made
docs/        PRD, architecture, design references
```

## Running the checks (for whoever runs the build)

```
pnpm install
pnpm test        # money and QR rules
pnpm db:test     # database security and ledger rules (needs Postgres 16 installed)
```

## Next phase

See `specs/platform/BUILD-PLAN.md`. The next slice needs the accounts listed there.
