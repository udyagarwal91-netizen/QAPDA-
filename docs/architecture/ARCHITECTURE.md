# QAPDA Architecture

Approved by Param on 20 Nov 2026 (all eight decisions in "Decisions" below). The original document
is the "QAPDA Architecture Proposal" Claude Doc; this file is the copy the build follows.
Money rules were clarified the same day (see `docs/prd` Sections 17, 18, 20 and `decisions/0001-architecture.md`).

## Summary

One modular codebase on managed services, hosted in India: six apps sharing nine core services and
one Postgres database, with strict walls between modules. That gives independent app upgrades by
prompt, money-safe settlement and 500-brand scale without a server team.

## Design principles

1. **Boring, popular tools.** AI writes its best code in the most-used frameworks. Nothing exotic, nothing self-hosted.
2. **Managed over operated.** Database, hosting, jobs, payments and messaging are all managed services.
3. **Walls between modules.** An app calls a core service only through its published interface, never its tables.
4. **Money is never edited, only added to.** Every rupee movement is a new ledger line; corrections are reversing lines.
5. **The database enforces who sees what.** Row-level security in Postgres, not in screens.

## System map

![System map](system-map.png)

Apps never talk to each other or to the database directly: every request goes through a core service,
and every core service writes to the one Postgres database under row-level security.

## Technology stack (TypeScript end to end)

| Layer | Choice | Why |
| --- | --- | --- |
| Web apps (Brand Panel, Admin, Customer) | Next.js + Tailwind + shadcn/ui | Most widely used React framework; Customer ships as an installable PWA |
| Mobile apps (Store OS, Fleet) | Expo (React Native) | POS needs camera scanning, Bluetooth printers, offline billing; Fleet needs background GPS |
| Database | Supabase Postgres, Mumbai | Real Postgres, row-level security, partitioning, point-in-time recovery |
| Login | Supabase Auth + MSG91 OTP | Phone OTP; authenticator 2FA for brand owners, accounts, admin |
| Files & images | Supabase Storage + CDN | Product images, KYC documents (private), sticker PDFs |
| Hosting | Vercel (Mumbai) | Push to deploy, QA preview links, one-click rollback |
| Background jobs | Inngest | AI images, bulk uploads, sticker PDFs, day-30 clock, weekly settlement |
| Payments | Razorpay Gateway + Route + RazorpayX | UPI, cards, doorstep QR; escrow and split; payouts |
| WhatsApp | Meta-approved BSP (Gupshup, AiSensy or Wati) | Catalogue, bot, campaigns |
| Voice | Sarvam AI | Hindi, Tamil, Telugu, Kannada speech |
| AI reasoning | Claude (Anthropic API) | Assistant, listing, descriptions, Stage 5 test agent |
| AI images | fal.ai or Replicate | Flat-lay to model, clean backgrounds |
| Edge security | Cloudflare | WAF, DDoS, bot protection, rate limits |
| Monitoring | Sentry + Supabase logs | Errors, slow pages, alerts to WhatsApp |
| Testing | Vitest, Playwright, k6 | Unit, end-to-end role journeys, stress |

## Data model and isolation

| Schema | Main tables | Owned by |
| --- | --- | --- |
| identity | organisations (QAPDA, brand, franchisee), users, memberships/roles, KYC | Auth |
| catalog | products (master SKU), skus (colour × size), selling_units (box rules), images, price rules | Catalog |
| inventory | pieces, boxes, scan_events, stock audits | QR & inventory |
| orders | b2b_orders, b2c_orders, order_lines, returns, routing decisions | Orders |
| ledger | accounts, journal_entries, journal_lines, settlement_runs, payouts | Ledger |
| payments | collections, gateway_events, refunds, reconciliations | Payments |
| territory | territories (map polygons), franchisee performance, referrals | Routing |
| ai | wallet, ai_jobs, assistant_actions, usage | AI gateway |
| audit | audit events (append-only) | Platform |

Every business row carries `org_id`; row-level security returns only the user's organisation's rows
(QAPDA staff excepted, and logged). Money is whole paise (integers). Built so far: identity, catalog,
inventory, ledger, audit — see `supabase/migrations`.

## QR and scan service

- Piece QR = `https://q.qapda.in/p/<serial>`; box QR = `https://q.qapda.in/b/<serial>`.
- Serials: 9 random characters + 1 check character (Luhn mod 32) from an alphabet with no 0/O/1/I —
  about 3.5 × 10^13 codes; every single-character typo is caught. Issued to brands in blocks before printing.
- Sticker PDFs (MRP + QR + printed serial) rendered by a background job; the brand prints and sticks them.
- One row per piece (child SKU, brand, MRP, current box, holder, status, receipt date), partitioned by season.
- Every scan is an append-only event; current status is derived, so any piece's history can be replayed.
- Box QR created when packing closes; a return creates a new return-box record (re-boxing allowed).
- Offline scanning queues on the device; the server re-checks every queued scan.
- Daily job: alert at day 25, close returnability at day 30 and post the brand's payable.

## Payments, ledger and settlement

Money moves through Razorpay; who is owed what lives in QAPDA's own ledger; the two are reconciled nightly.

- **Collections:** online orders, rider doorstep UPI QR, shop UPI on the QAPDA QR, franchisee fees and
  wallet recharges go into a Razorpay Route escrow controlled by QAPDA. Shop cash stays with the retailer.
- **Ledger:** double-entry, append-only, balanced entries enforced by the database, one idempotency key per event,
  each entry linked to its order and piece serial. Events and rules: `specs/ledger/SPEC.md`.
- **Franchisee money (clarified 20 Nov 2026):** fee F → goods worth 2F at MRP; brands paid their rate (≤ 50% MRP)
  at day 30, first stock out of the fee; retailer pays MRP minus his refill margin when he refills; QAPDA keeps
  refill price − brand rate, plus an agreed cut on online sales it collects.
- **Weekly settlement run:** take entries whose return window has closed → net balance per party → payouts via
  RazorpayX (second approval above threshold) → negative franchisee balance due in 3 days, then from the fee →
  statements, GST invoices, TCS/TDS lines on WhatsApp → lock; disputes within 7 days adjust next run.
- Invoices are a separate layer from money logic, so a legal change to the invoice chain touches templates only.

## AI layer

- One **AI gateway** module; no app calls an AI provider directly.
- Assistant (voice and chat, every app): Sarvam speech ↔ text, Claude decides; it acts through the same app
  functions the screens use, with the user's own login, so row-level security limits it exactly like the user.
  Anything that changes money, stock or orders shows a summary card and runs only after Confirm. Every action logged.
- Listing AI: image model for flat-lay → model images; Claude suggests category, colours, HSN, title, description.
- Metering: wallet hold before a paid action → debit on success, release on failure. Same for WhatsApp and ads.

## Security

| Layer | Protection |
| --- | --- |
| Edge | Cloudflare WAF, DDoS/bot protection, rate limits on login, OTP and APIs |
| Login | Phone OTP; mandatory authenticator 2FA for brand owner, accounts, admin; lockout after 5 failures; remote logout |
| Sensitive actions | Fresh 2FA for bank-detail changes + 24-hour payout hold; second approver above thresholds |
| Data access | Row-level security on every table; service keys only in server code |
| Database | Encryption at rest/in transit; daily backups + point-in-time recovery; monthly restore drill; least-privilege roles |
| Files | KYC in a private bucket, short-lived links only |
| Payments | No card data held; webhook signatures verified; nightly reconciliation |
| Code | Secrets never in the repo; dependency scanning; OWASP checks in Stage 3 |
| Audit | Append-only audit log of users and assistant |
| Monitoring | Sentry; unusual-login and unusual-refund alerts |

External penetration test before go-live. Core data stays in Mumbai (DPDP Act).

## Scale plan

| Target | How it is met |
| --- | --- |
| 5 lakh new SKUs a season, peak 25,000/day | Background bulk jobs in chunks of 500 rows |
| ~15 crore piece serials a season, 100 crore+ lifetime | Pieces and scans partitioned by season; closed seasons archived |
| 200+ scans/second | One indexed lookup per scan via pooling; offline queues smooth spikes |
| 5,000 → 50,000 concurrent users | Serverless apps; database compute raised in steps |
| 1,000-SKU upload in 15 minutes | Parallel jobs; validation report streamed |
| AI images 99% within 10 minutes | Queue with per-provider limits |
| Pages < 2 s, scans < 1 s | Mumbai hosting, CDN, paged lists |
| 99.9% uptime; ≤ 5 min data at risk; back in 1 hour | Managed HA database, PITR, instant rollback |

Stage 3 stress tests run at 2× these numbers before go-live.

## Environments and the five-stage pipeline

| Environment | Where | Data |
| --- | --- | --- |
| Local | Laptop / build machine | Generated dummy data |
| QA | qa.qapda.in, own Supabase project, Razorpay test mode | Dummy data at full season volume |
| Production | app.qapda.in and store apps | Real |

| Stage | What runs | Gate |
| --- | --- | --- |
| 1. Local testing | Unit + feature tests, scripted role journeys, stress scripts | All green, no critical bugs |
| 2. Manual testing | Param follows `specs/<module>/tests/plain-english.md` and tries to break it | Param signs off |
| 3. QA testing | 3a bug/feature online; 3b pilot users + stress at 2×; 3c full use-case library; security scan; pen test before first go-live | All pass, Param approves |
| 4. Live | Behind a feature switch to one pincode / a few franchisees, then wider | Stable; rollback ready |
| 5. AI assistant testing | Claude test agent runs use cases as each role on QA; read-only checks on live | Weekly report to Param |

## Repository structure

See `CLAUDE.md` for the layout and hard rules. A change request: Param's prompt names the app → a Claude Code
session reads that app's spec and the core interfaces it uses → builds on its own branch → automated checks →
fresh review session against the spec → Stages 1–4 → Param approves → released; spec and changelog updated.

## Build order

![Build timeline](build-timeline.png)

| Phase | Delivers | Done when |
| --- | --- | --- |
| Foundation (wk 1–2) | Repo, environments, auth and roles, admin shell, CI; Razorpay Route, BSP, SMS applications filed | Admin logs in on QA; roles work |
| B2B core (wk 3–12) | Brand onboarding + listing (master SKU, child SKUs, boxes); sticker files; packing with box QR; franchisee onboarding + fee; multi-brand cart; box-wise receiving; ledger v1; day-30 clock + brand payouts | Real brand lists, packs, ships; real franchisee pays, orders, receives by scan |
| Shop (wk 13–15) | Store OS POS with GST invoice and locked QAPDA prices, own products, cash/UPI, stock audit, refill, weekly settlement | A week of real shop sales settles to the rupee |
| Pilot gate (wk 15) | 3 brands, 10 franchisees, one pincode | Two clean weekly settlements |
| B2C and delivery (wk 16–23) | Customer PWA, territory routing, own delivery boy, Fleet app, B2C returns, WhatsApp bot | Order routed, delivered, settled with no manual help |
| AI and scale (wk 24–30) | AI listing + wallet, assistant in every app, bulk upload, stress at 2×, pen test | Stage 3 gates passed at full targets |

## Running costs (approximate, verify before signing up)

Pilot ≈ ₹15,000–25,000 a month; at 500 brands ≈ ₹1–2.5 lakh a month, before pass-through costs
(AI, WhatsApp, gateway fees), which are charged to wallets or sit in the settlement waterfall.

## Risks

| Risk | Mitigation |
| --- | --- |
| Solo review of AI-written ledger and security code | Part-time senior engineer reviews `core/ledger`, `core/payments` and security before each go-live |
| Razorpay Route approval and per-party KYC | Apply in week 1; KYC built into onboarding |
| WhatsApp BSP and template approvals | Start in week 1 |
| Legal team changes the invoice chain | Invoices separate from ledger logic |
| Scope: 6 apps, 9 services | Pilot gate after B2B + Shop |
| Bluetooth printer variety | Certify two or three low-cost printer models |

## Decisions (approved 20 Nov 2026)

- [x] Modular monolith in one repository
- [x] Stack as above, data in Mumbai
- [x] Expo native apps for Store OS and Fleet; web/PWA for the rest
- [x] Razorpay Route + RazorpayX for all collections and payouts
- [x] Append-only double-entry ledger as the source of truth for money
- [x] One AI gateway with wallet metering
- [x] Build order and pilot gate as above
- [x] A part-time senior reviewer for money and security code
