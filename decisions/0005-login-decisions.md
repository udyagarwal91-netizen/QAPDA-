# 0005 Login and KYC decisions — Param, 25 Nov 2026

Answered in chat while starting step 2 (core/auth):

1. **Franchisee owners also need the authenticator app** at every login, like Brand Owner, Accounts, QAPDA Admin and
   QAPDA Ops (PRD 23: two-factor for "any role that touches money"). Cashier and Delivery Boy do not.
2. **KYC is checked by hand for now.** The form validates GST, PAN and IFSC formats (including the GST check digit); a QAPDA
   admin or ops user reviews the documents. Automatic GST/PAN look-up and auto-fill switch on when a provider is chosen.
3. **Both QAPDA Admin and QAPDA Ops can approve or reject** brands and franchisees.
4. **Phone OTP for everyone**, no passwords. Two-factor as in point 1.

Proposed defaults (not from the PRD — Param can change them any time, see docs/OPEN-QUESTIONS.md #12):
- Web apps log a user out after 12 hours without activity; Store OS after 30 days.
