# Build plan (from the approved Architecture Proposal, Section 13)

| Phase | Weeks | Status |
|---|---|---|
| Foundation | 1–2 | Done — database, security, ledger, QR; app setup, login, admin shell (steps 1–3 of NEXT-SLICE-PROMPT) |
| B2B core | 3–12 | In progress — stickers, box labels, offline scans, receive by box, return boxing; catalog and Brand Panel listing (step 4). franchisee joining + fee by bank transfer, first B2B order split by brand (Store OS web version). packing station with QR scanning, stickers, box labels, dispatch (step 6). receive by box in Store OS (step 7) |
| Shop: POS, settlement | 13–15 | Built on QA — POS (cash / UPI / card via gateway, GST invoice, returns), own products, stock and stock count, refill, replace and refund, day-30 close, weekly settlement (steps 8–13). offline cash billing (step 22) |
| Pilot gate: 3 brands, 10 franchisees, one pincode | 15 | |
| B2C and delivery | 16–23 | Built on QA — customer web app, online orders, pick by scan, own boy or QAPDA rider, delivery code, settlement after the return window (step 14). Not yet: customer returns / reverse pickup, try-and-buy, online GST invoice, own products online, maps and live tracking, WhatsApp |
| AI and scale | 24–30 | Started on QA — brand wallet with gateway recharge, rate card, AI listing and WhatsApp campaigns / bot behind test stand-ins (step 20). Not yet: real AI model, WhatsApp provider, GST invoice on recharge |
| Full launch | 30 | |

## Specs ready for the next slice
`specs/auth`, `specs/catalog`, `specs/orders`, `specs/brand-panel`, `specs/store-os`, `specs/admin`.
First prompt for Claude Code: `specs/platform/NEXT-SLICE-PROMPT.md`.

## QA environment (done 25 Nov 2026)
Supabase `qapda-qa` (Mumbai, free plan) with all migrations; Admin at https://qapda-admin.vercel.app and Brand Panel at
https://qapda-brand-panel.vercel.app. Details: `decisions/0004-qa-environment.md`.

## Accounts Param must open (in his / the LLP's name)
Start the slow ones in week 1: Razorpay Route and the WhatsApp BSP take weeks to approve.

| Account | Why | Lead time |
|---|---|---|
| GitHub (organisation `qapda`) | Holds this code; connects to Claude Code | Same day |
| Supabase (Pro, Mumbai region) — two projects: `qapda-qa`, `qapda-prod` | Database, login, files | Same day |
| Vercel (Pro) | Hosting web apps and QA links | Same day |
| Razorpay (Payment Gateway + Route + RazorpayX) | Collections, escrow, payouts | 2–6 weeks (marketplace review) |
| WhatsApp BSP (Gupshup, AiSensy or Wati) + Meta Business verification | Bot and campaigns | 2–4 weeks |
| MSG91 + DLT registration | OTP SMS | 1–2 weeks |
| Domain `qapda.in` + Cloudflare | Web addresses, security | Same day |
| Expo (EAS) | Store OS and Fleet app builds | Same day |
| Anthropic API, Sarvam AI, fal.ai | AI assistant, voice, images | Same day (needed from week 24) |

Never paste passwords or keys into a chat. Each service's keys go into Supabase / Vercel settings, and `.env.example` lists the names.
