# Changelog — brand-panel

## 28 Nov 2026 — Wallet shows Razorpay errors
- A Razorpay error during a recharge (for example the gateway refusing) is now shown on the payment step instead of nothing happening.

## 28 Nov 2026 — Pay with Razorpay (decision 0041)
- When the gateway is Razorpay, payment screens open Razorpay Checkout; the server verifies the payment. Test buttons stay in mock mode.

## 0.3.0 — 2026-11-25
- Step 4: Products list, five-tab product editor (Setup, Images, SKUs, Selling units, Buyer view) with live side panel,
  Save / Go live with reasons, CSV bulk upload with per-row problems. Switches `catalog.listing`, `catalog.bulk_upload`.

## 0.2.0 — 2026-11-25
- Step 2: login with authenticator, role-based menu, register + KYC upload, Team, Bank details, My account.

## 0.1.0 — 2026-11-20
- Step 1: app frame.

## 0.4.0 — 2026-11-26
- Orders: to pack (oldest first), ship-to, boxes to pack (exact contents), pick list, Start packing.

## 0.5.0 — 2026-11-26
- Stickers screen (roll 50 × 25 mm or A4 PDF, void a sticker), packing station (camera or scanner, exact-contents check,
  seal + box label PDF, dispatch). Switches `inventory.qr_stickers`, `inventory.box_labels`.

## 0.6.0 — 2026-11-26
- Order page: number of boxes dispatched, "Received by the shop", and receiving problems raised by the shop.

## 0.7.0 — 2026-11-27
- Returns: boxes on the way, "Box arrived — check it" (scan each piece; confirm; missing reported), checked list.

## 0.8.0 — 2026-11-27
- Settlements: amount owed now, weekly statements and their payout references.

## 0.9.0 — 2026-11-27
- Consignment stock: pieces and value at each shop, returnable / closing / past day 30, sold, on the way.

## Wallet, AI & WhatsApp — 2026-11-27
- Migration 0029: new Wallet & AI screen (/wallet); catalogue managers can use it for AI listing. Decision 0024.
