# 0004 QA environment set up — 25 Nov 2026

Set up from a Claude Code cloud session with Param's approval. No keys are stored in this repository.

| What | Where | Notes |
|---|---|---|
| Database `qapda-qa` | Supabase, Mumbai (ap-south-1), Postgres 17, **free plan** | Project ref `olmriqheazgbynblthfu`. Migrations 0001–0007 applied and recorded in `supabase_migrations.schema_migrations` (versions 0001–0007), so `supabase db push` sees them as applied. |
| Admin app | Vercel project `qapda-admin` → https://qapda-admin.vercel.app | Root `apps/admin`, Node 22. |
| Brand Panel app | Vercel project `qapda-brand-panel` → https://qapda-brand-panel.vercel.app | Root `apps/brand-panel`, Node 22. |

- Both Vercel projects have `SUPABASE_URL` and `SUPABASE_ANON_KEY` (Supabase's *publishable* key — the public one). No secret
  or service key is set on Vercel.
- `db/tests/checks*.sql` were run against `qapda-qa` inside one transaction that was rolled back: all passed, no test data left.
  A planted failing assertion was reported, proving failures surface. All 13 business tables have row-level security on.
- Supabase security advisor: 2 warnings (`ledger.refuse_change`, `ledger.check_balanced` have a mutable search_path).
  Fix is a new migration in money code → separate reviewed change (CLAUDE.md rule 8).
- Deploys are currently pushed from a Claude session. Connecting the GitHub repository in each Vercel project
  (Settings → Git) makes every merge to `main` deploy automatically.
- Move to Supabase Pro (and a separate `qapda-prod`) before the pilot with real brands, as the build plan says.
