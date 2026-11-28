# Going live — what Param connects, and where it plugs in (28 Nov 2026)

The whole PRD that can run without outside accounts is built, tested and merged (PR #2). Everything below is wired to a
**test stand-in** today; each item says what Param opens, what Claude then does, and what does not change.
Rule for every item: keys are added through the secure credential form or the environment's secret settings — never
pasted in chat, never in the code, never in an app.

| # | Account | Why | Lead time | Where it plugs in (stand-in today) |
|---|---|---|---|---|
| 1 | **Razorpay** (Payment Gateway) | Real UPI / card for POS, refills, dues, wallet top-ups, online orders | 2–6 weeks (marketplace review) | **Built and tested in test mode on QA** (decisions 0041, 0042): `razorpay` Edge Function (order, verify, webhook, 15-minute sweep, refunds). Production: set function secrets `RAZORPAY_KEY_ID` / `RAZORPAY_KEY_SECRET` (live), `RAZORPAY_WEBHOOK_SECRET`, `QAPDA_SWEEP_SECRET`, `QAPDA_ENV=production`; Vault `razorpay_sweep_url`, `razorpay_sweep_secret`; Razorpay Dashboard → Webhooks → URL `…/functions/v1/razorpay`, events payment.captured, payment.authorized, order.paid, refund.processed, refund.failed. Then Admin → Payments → gateway "razorpay". |
| 2 | **RazorpayX** | Weekly payouts to brands, shops, riders | with #1 | Admin → Settlements already does Start payout → Mark paid. Live: Start payout calls RazorpayX; its webhook records the UTR. Second approval above the threshold stays. |
| 3 | **WhatsApp provider (BSP)** — Gupshup, AiSensy or Wati, plus Meta Business verification | Bot, campaigns, daily shop summary, statements on WhatsApp, order updates | 2–4 weeks | Messages already queue in the outbox (Admin → Wallet, AI & WhatsApp). Live: a sender reads the outbox; the provider's webhook calls `engage.bot_reply`. Message templates need Meta approval. |
| 4 | **MSG91 + DLT registration** | OTP SMS for login | 1–2 weeks | Supabase Auth phone provider. Today: fixed test numbers with code 246810. |
| 5 | **Anthropic API** (Claude) | AI listing text and images, the voice/chat assistant (PRD 21) | same day | `core/ai-gateway`. Today: a built-in writer; image actions refunded. The assistant (PRD 21) is built after this key: every money / stock action shows a confirm card. |
| 6 | **Image model** (fal.ai or similar) and **Sarvam AI** (Indian-language voice) | Model photos, clean backgrounds; Hindi / Tamil / Telugu / Kannada voice | same day | Same gateway; costs come from the brand wallet with the price shown first (already built). |
| 7 | **Maps** (Google Maps or Ola Maps key) | Map-drawn territories, rider navigation, live tracking | same day | Today: territories are circles, distance is straight-line, the rider sees addresses. |
| 8 | **Expo (EAS)** | Installable Store OS and Fleet apps (Play Store / App Store), Bluetooth printers, background GPS | same day | Today: Store OS runs in the browser (works offline for cash). |
| 9 | **Domain `qapda.in` + Cloudflare** | Real web addresses | same day | Today: *.vercel.app test links. |
| 10 | **Supabase Pro + Vercel Pro**, second project `qapda-prod` | Production database and hosting | same day | Today: `qapda-qa` only. All 63 migrations replay onto prod; switches start off. |

## Business inputs Param still owes (no code until given)
- **QAPDA's GSTIN and invoice series** — GST invoices for QAPDA's own margin, commissions and delivery fees (PRD 20.5).
- **TCS / TDS** under GST and Section 194-O — rates and applicability from the CA, then they appear as statement lines.
- **Rolling reserve** for new or high-return retailers — optional in the PRD; say if wanted and the rule.
- **Real rates** to replace placeholders: AI and WhatsApp credit prices, sponsored placement ₹200/day, reverse freight
  ₹50/box, delivery slabs, rider pay ₹30, online cut 15%, own-goods service charge 5%, payout approval ₹50,000.

## Before switching on for real shops
1. Pilot gate (Build plan): 3 brands, 10 franchisees, one PIN code — switches can be turned on per brand / shop.
2. Turn on the live gateway only after a full test with Razorpay test keys on `qapda-qa`.
3. Any change to money code after this still needs a separate fresh review (CLAUDE.md rule 8).
