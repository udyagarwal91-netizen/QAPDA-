# Changelog — auth

## 0.1.0 — 2026-11-25
- Step 2: phone OTP login, authenticator 2FA (enforced in the database for money roles), roles (PRD 14.2),
  KYC registration with document upload, approvals by QAPDA Admin or Ops (decision 0005), team invitations,
  bank changes with fresh 2FA and a 24-hour hold, My sessions, idle logout, audit events.
- Migrations 0008, 0009, 0010. Database checks: 20 new. Unit tests: 11 new.
- Found by the end-to-end test on the live apps and fixed: browser could not read the Supabase settings;
  authenticator QR failed for phone-only users (0010).
