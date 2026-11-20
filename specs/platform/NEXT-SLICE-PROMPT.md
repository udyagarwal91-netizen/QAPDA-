# First prompt for the next Claude Code session

Copy everything between the lines into Claude Code, opened on this repository.

---

Read `CLAUDE.md`, then `docs/README.md`, then `specs/platform/BUILD-PLAN.md`.

We are finishing the Foundation phase and starting B2B core. Work in this order, one step per branch,
and stop after each step so I can test it:

1. Set up the monorepo for apps: Next.js apps `apps/admin` and `apps/brand-panel`, shared UI package, Supabase
   client package. Move `db/migrations` into the Supabase CLI layout without changing their content, and make
   `pnpm db:test` still pass.
2. Build `core/auth` from `specs/auth/SPEC.md`: phone OTP login, 2FA for the roles listed, roles, admin approval queue.
   Write the plain-English test script `specs/auth/tests/plain-english.md` first.
3. Admin shell from `specs/admin/SPEC.md`: login, approvals queue, MRP approvals, rate settings, tiers.
4. Catalog from `specs/catalog/SPEC.md` and the Brand Panel product screens from `specs/brand-panel/SPEC.md`,
   following `docs/reference/product-creation-admin.html`.

Rules: follow `CLAUDE.md` exactly; money only through `core/ledger`; never weaken a database security check;
if the PRD is unclear, stop and ask me. Use `.env.example` names; I will put real keys into Supabase and Vercel myself.

---
