# core/auth — specification (B2B core slice)

Sources: PRD 3.1 (KYC), 14.1–14.2 (brand onboarding and roles), 21 (security, as Section 23 after renumbering), Architecture "Security".

## Organisations and roles
- Organisation kinds: `qapda`, `brand`, `franchisee`. Status: pending → approved → suspended / exited.
- Roles (already in `supabase/migrations/0001_identity.sql`):
  - QAPDA: `qapda_admin`, `qapda_ops`
  - Brand: `brand_owner`, `catalog_manager`, `packing`, `accounts`, `returns_desk`
  - Franchisee: `franchisee_owner`, `cashier`, `delivery_boy`
- Many users per organisation, each with their own login. No shared logins.

## Login
- Phone + OTP (MSG91) for everyone.
- Authenticator-app 2FA **mandatory** for `brand_owner`, `accounts`, `qapda_admin`, `qapda_ops` and `franchisee_owner`
  (decision 0005). Enforced in the database: without the second factor these users see no data.
- Lock after 5 failed attempts for 15 minutes; alert the user on WhatsApp.
- Session list per user with "log out other devices".

## KYC
- Brand and franchisee registration: GST, PAN, authorised person, bank account, address.
- Until a verification provider is chosen: formats checked on entry (GST check digit, PAN, IFSC) and QAPDA reviews by hand
  (decision 0005). Later: GST and PAN verified through a verification API; legal name and address auto-filled from GST.
- KYC documents stored in a private bucket; viewed only through links that expire within 5 minutes.
- QAPDA Admin **or QAPDA Ops** approves or rejects with a note (decision 0005); only approved organisations can transact.

## Sensitive actions
- Changing bank details: fresh 2FA + 24-hour hold before any payout goes to the new account.
- Every role change, approval and bank change goes to `audit.events`.

## Not in this slice
DPDP consent screens and data-deletion requests (AI and scale phase).

## Built in step 2 (25 Nov 2026)
- **Database** (migrations 0008–0010): second factor enforced in the data rules for `brand_owner`, `accounts`,
  `qapda_admin`, `qapda_ops`, `franchisee_owner`; catalog writes only by approved organisations and listing roles;
  `kyc_applications`, `bank_accounts` (never edited; 24-hour hold), `invitations`, `mfa_attempts`; functions
  `register_organisation`, `resubmit_kyc`, `attach_kyc_documents`, `decide_kyc` (Admin or Ops), `set_org_status`,
  `invite_member`, `revoke_invitation`, `accept_my_invitations`, `remove_member`, `team`, `set_bank_account`
  (authenticator within 10 minutes), `log_kyc_document_view`, `my_sessions`, `my_login_state`; every action audited;
  private `kyc-documents` storage (owner uploads into his organisation's folder; owner and QAPDA staff read).
- **Hooks**: SMS sending is held back until MSG91 (test numbers only); authenticator 5-strikes lock is written and
  tested (`mfa_verification_attempt_hook`) and switches on with Supabase Pro.
- **Phone users** carry an internal label `<phone>@phone.qapda.invalid` because Supabase names authenticator entries
  after an email (0010). It never receives mail and email login is off.
- **Code**: `core/auth` (GST check digit, PAN, IFSC, account, mobile; role matrix; bank cooling; calls to the functions).
- **Screens**: `packages/auth-ui` (login: phone → code → authenticator set-up or code; My sessions; 12-hour idle
  logout). Brand Panel: login, role-based menu, register + KYC upload, Team, Bank details, My account. Admin: login
  (staff only), My account. Approvals screen: step 3.

## Limits today (say so when testing)
| Rule | Status |
|---|---|
| 5 wrong authenticator codes → 15-minute lock | Built and tested; needs Supabase Pro to switch on (auth hook is a paid feature) |
| 5 wrong SMS codes → lock per number | Supabase cannot count failed SMS codes per number. Protection today: code expires in 60 s, one new code per number every 5 s, 30 codes per hour per project, 30 checks per 5 minutes per device. Revisit with MSG91 |
| Session timeout | 12-hour idle logout in the web apps (this device). Server-side timeout needs Supabase Pro |
| New-device alert, lock alert | Needs WhatsApp BSP (later) |
| GST/PAN auto-fill | Needs a verification provider (OPEN-QUESTIONS #13); QAPDA reviews by hand |
