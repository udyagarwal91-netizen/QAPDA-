# Changelog — engage

## 0.1.0 — 2026-11-27
- Migration 0029 (money code — fresh review before merge): brand wallet, rate card, AI listing stand-in, WhatsApp campaigns
  with outbox, WhatsApp bot. core/engage client. Brand Panel /wallet, Admin /engage, customer /whatsapp. Decision 0024.
- 0030: AI listing works for a product with no SKUs or colours (empty lists, not null). WhatsApp test chat open without login.
- 0031: anonymous visitors (WhatsApp webhook, test chat) can call only the bot.

## 0.2.0 — 2026-11-27
- Migration 0032: daily WhatsApp summary to each shop owner at 9:05 pm IST (outbox), `engage.my_summary` on Store OS
  → My money. Switch `engage.daily_summary`. Decision 0025.

## 0.3.0 — 2026-11-27
- Migration 0050 (money code): sponsored placements — `engage.ad_campaigns`, `ad_days`, `start_ad`, `stop_ad`, daily
  `bill_ads` (cron), `sponsored`, `count_views`; rate `ad_day`. Brand Panel Wallet & AI card; customer app and Store OS
  catalogue show sponsored products first. Decision 0036.

## 0.3.1 — 2026-11-27
- Migration 0052 (money code, from the money review of 0050): two starts for one product at once no longer make two paid
  placements; a placement stopped while the daily job runs is not charged; never more days than bought; no charge for a
  date before the start or after today; view counting never waits on billing; staff can run `bill_ads()` without a date.

## 0.3.2 — 2026-11-27
- Migration 0054 (money code, from the money review of 0051/0052/0053): only today can be charged; a past day (not shown)
  is never charged (P1). `checks_0050` / `checks_0052` no longer bill past days.

## 0.3.3 — 2026-11-27
- Migration 0055 (money code, from the money review of 0054): the daily job charges nothing while `engage.ads` is switched
  off (Q1), and a run for a date other than today changes nothing — it no longer ends a placement already paid for today (Q2).

## 0.3.4 — 2026-11-27
- Migration 0056 (money code, from the money review of 0055): a placement can be bought only while `engage.ads` is on for
  everyone. A brand switched on by itself no longer pays day 1 for a placement customers cannot see (R1).

## 0.4.0 — 2026-11-28
- Migration 0057 (money code): a placement whose product is not live is paused with no charge; a placement stopped
  today keeps showing until midnight (no further charge). Decision 0038 (Param).

## 0.4.1 — 2026-11-28
- Migration 0058 (money code, from the money review of 0057): a product whose placement was stopped today (still shown
  until midnight) cannot be started again the same day, so today is not charged twice (S1). SPEC and tests 11–13.
