# Changelog — engage

## 0.1.0 — 2026-11-27
- Migration 0029 (money code — fresh review before merge): brand wallet, rate card, AI listing stand-in, WhatsApp campaigns
  with outbox, WhatsApp bot. core/engage client. Brand Panel /wallet, Admin /engage, customer /whatsapp. Decision 0024.
- 0030: AI listing works for a product with no SKUs or colours (empty lists, not null). WhatsApp test chat open without login.
- 0031: anonymous visitors (WhatsApp webhook, test chat) can call only the bot.

## 0.2.0 — 2026-11-27
- Migration 0032: daily WhatsApp summary to each shop owner at 9:05 pm IST (outbox), `engage.my_summary` on Store OS
  → My money. Switch `engage.daily_summary`. Decision 0025.
