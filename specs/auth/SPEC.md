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
