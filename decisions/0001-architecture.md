# 0001 Architecture approved — 20 Nov 2026

Approved by Param (QAPDA Architecture Proposal, Section 15):

1. Modular monolith in one repository, not microservices.
2. Stack: Next.js web, Expo mobile (Store OS, Fleet), Supabase Postgres in Mumbai, Vercel, Inngest, Cloudflare.
3. Expo native apps for Store OS and Fleet; web / PWA for the rest.
4. Razorpay Route + RazorpayX for all collections and payouts.
5. Append-only double-entry ledger as the source of truth for money.
6. One AI gateway with wallet metering.
7. Build order and pilot gate at week 15.
8. A part-time senior reviewer for money and security code.

# 0002 Implementation choices in the Foundation phase

- QR serials use a check character (Luhn mod 32) so hand-typed serials from damaged stickers are verified.
- The database, not app code, enforces: balanced entries, no ledger edits, the 50% brand-rate cap, and
  per-organisation visibility. Brands cannot see other brands' products or rates; franchisees see live brand catalogue only.
- `stock_clearing` per franchisee carries the brand cost of stock at the franchisee: debited when a piece passes
  day 30, credited by refill payments. First stock is backed by the franchisee fee, which stays held for a refund.

# 0003 Franchisee model clarified by Param — 20 Nov 2026

The retailer pays when he refills (MRP minus his configurable margin), not when a piece sells. QAPDA keeps
refill price minus brand rate, plus an agreed cut on online sales it collects. Shop cash sales post no money.
