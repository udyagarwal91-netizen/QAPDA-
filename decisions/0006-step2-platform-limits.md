# 0006 Step 2 platform choices and limits — 25 Nov 2026

- **Data rules enforce the second factor.** Money roles get no rows and no actions until their token says the
  authenticator was passed (`aal2`). Screens follow, but the database is the guard (CLAUDE.md rule 5).
- **All identity changes go through database functions** that check the caller and write `audit.events`. Apps read
  identity tables under row-level security and never write them.
- **Phone users get an internal email label** (`<phone>@phone.qapda.invalid`, migration 0010) because Supabase's
  authenticator set-up needs one. Email login is off; the domain is reserved and cannot receive mail.
- **On the Supabase free plan** the authenticator-lockout hook and server-side session timeouts are unavailable.
  Both are built; they switch on with Pro, before the pilot (BUILD-PLAN). Failed SMS codes cannot be counted per number
  with Supabase SMS login; protection is short expiry plus Supabase rate limits (30 codes per hour per project in QA).
- **QA test data**: Demo Brand, Demo Shop, QAPDA and 15 test numbers with a fixed code exist only in `qapda-qa`
  (valid until 31 Mar 2027). Step-2 switches are on in `qapda-qa` only.
