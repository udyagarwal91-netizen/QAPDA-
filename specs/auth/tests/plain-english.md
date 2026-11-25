# Login, roles and KYC — plain-English test script (step 2, for Param)

**How to test (qapda-qa):** open https://qapda-brand-panel.vercel.app or https://qapda-admin.vercel.app. Test numbers
log in with code **246810** (no SMS is sent): 90000 00001 QAPDA Admin · 90000 00002 Demo Brand owner ·
90000 00003 catalog manager · 90000 00004 packing · 90000 00005 Demo Shop owner · 90000 00006 cashier ·
90000 00007, 00008, 00009 and 00012–15 are new users (try registering a brand). 90000 00010 and 00011 each already
registered a "Test Registration Brand" that waits for approval (useful for step 3). Owners and admin set up an authenticator app on first login.

Sources: `specs/auth/SPEC.md`, PRD 3.1 (KYC), 14.1–14.2 (brand onboarding and roles), 23 (security).
Each line is one thing Param (or a tester) does and what must happen. Testing uses Supabase test phone numbers
(fixed OTP, no SMS) until MSG91 is live. Lines marked **[later]** need an account that is not open yet.

## A. Logging in with your phone
1. Open the Brand Panel. Enter your mobile number. An OTP arrives by SMS **[later: MSG91]** — for testing, a test
   number gets a fixed OTP. Enter it → you are in.
2. Enter a wrong OTP → "Wrong or expired code". The code expires after 60 seconds and only a limited number of codes
   and checks are allowed per hour **[a per-number 5-strikes lock is not possible with Supabase's SMS login — see
   SPEC "Limits today"; the WhatsApp alert comes later]**.
3. Ask for a new OTP 10 times in a minute → slowed down ("Try again in a minute").
4. A number that is not registered gets the same screens as a registered one — no one can find out who is a user.
5. Leave the Admin open and untouched for 12 hours → you are logged out and must log in again (Store OS: 30 days).

## B. Two-factor login (authenticator app)
6. A Brand Owner logs in for the first time → must set up an authenticator app (scan a QR with Google Authenticator
   or similar, type the 6-digit code) before reaching any screen.
7. Next login: phone OTP, then the 6-digit authenticator code. Wrong authenticator code 5 times → locked 15 minutes
   **[built and tested in the database; switches on with Supabase Pro]**.
8. Same for Accounts, QAPDA Admin, QAPDA Ops and the Franchisee Owner. Catalog Manager, Packing, Returns Desk,
   Cashier and Delivery Boy are not asked for it.
9. Even with the right phone OTP, a Brand Owner who skips the authenticator step cannot see any brand data —
   the database refuses, not just the screen.

## C. Devices and sessions
10. Log in on a new phone or browser → the user gets an alert "New login on <device>, <city>, <time>" **[later: WhatsApp]**.
11. Open "My sessions": every device you are logged in on is listed. Press "Log out other devices" → those devices
    are logged out at their next click.

## D. Registering a brand or a franchisee (KYC)
12. Register a new brand: GST, PAN, authorised person, bank account, address. With a valid GST the legal name and
    address fill in by themselves **[later: verification API — for now QAPDA checks by hand]**. Upload KYC documents.
13. A wrong GST or PAN format, or a GST number with a wrong check digit, is refused on the spot with a clear message.
14. After submitting, the brand sees "Waiting for QAPDA approval". It cannot list products, order or receive money.
15. The same for a franchisee registering in Store OS (fee payment comes in a later step).
16. KYC documents are never public: an admin opening one gets a link that stops working after 5 minutes.
    A brand cannot open another brand's documents, even with the link.

## E. Admin approval queue
17. QAPDA Admin opens "Approvals": every pending brand and franchisee, oldest first, with their KYC details and documents.
18. Approve with a note → the brand can now work. Reject with a note → the brand sees the reason and can fix and resubmit.
19. Every approval, rejection and every view of a KYC document appears in the audit log with who, when and what.
20. Both QAPDA Admin and QAPDA Ops can approve or reject. A brand or franchisee user can never approve anything.

## F. Team and roles (PRD 14.2)
21. Brand Owner invites a Catalog Manager by phone number → that person logs in with their own phone. No shared logins.
22. Catalog Manager sees Products and Bulk upload; does not see Settlements or bank details.
23. Packing user sees only Orders, Packing and Stickers.
24. Accounts sees settlements and invoices; cannot edit products.
25. Returns Desk sees only Returns.
26. A user removed from the team is logged out everywhere at once.
27. Changing anyone's role is written to the audit log.
28. Franchisee owner invites a Cashier and a Delivery Boy the same way; they see only their own screens in Store OS.

## G. Bank details (money-change protection)
29. Brand Owner changes the bank account → must pass two-factor again first.
30. For 24 hours after the change, no payout goes to the new account; the screen says when it becomes active.
    The owner is alerted **[later: WhatsApp]**. The change is in the audit log.

## H. Walls between organisations (re-checked in every release)
31. Brand A logged in cannot see Brand B's products, rates, team, documents or money — tried through the screens
    and directly against the database.
32. A user who belongs to two organisations (e.g. a cashier at two shops) picks which one to work in and sees only that one.
33. A suspended brand or franchisee can still log in to see its status but cannot change anything.

## Switches
34. Self-registration, KYC verification and the approval queue each sit behind a feature switch, off until QAPDA turns them on.
