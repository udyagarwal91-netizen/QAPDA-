# 0009 Fee by bank transfer; Store OS on Expo with a web version first — Param, 25 Nov 2026

1. **Until Razorpay is live, the franchisee fee is paid by bank transfer.** The shop owner chooses a tier, pays QAPDA's
   bank account (shown in the app; set by QAPDA staff in Admin → Fee payments) and enters the bank reference (UTR) and
   date. The amount is worked out by the system (tier fee; an upgrade pays only the difference, PRD 18.3). QAPDA staff
   check the bank statement and confirm or reject with a reason. One open claim per shop; a UTR can be used once.
2. **Confirming posts the ledger entry** `franchisee_fee_paid` — debit `escrow_cash` (QAPDA's held money), credit
   `franchisee_fee_held` — exactly as core/ledger `franchiseeFeePaid`. Purchase limit = 2 × confirmed fees.
   This is money code: migration 0013 needs a separate fresh review before it is merged (CLAUDE.md rule 8).
3. **Store OS is built with Expo (Architecture decision 3)**; its **web version** is published on Vercel
   (https://qapda-store-os.vercel.app) so it can be tried without an Expo account. The Expo account is needed only for
   an installable phone build (camera scanning at the counter, Bluetooth printer, offline billing) — asked for then.
   The web version is built with `pnpm --filter @qapda/store-os build:web` (SUPABASE_URL and SUPABASE_ANON_KEY set) and
   the `dist` folder is published as the `qapda-store-os` Vercel project.
4. Not yet (next steps): the compulsory first order filling the limit, and the compulsory upgrade order of 2 × the top-up
   (PRD 18.1, 18.3) — they come with the B2B cart.
