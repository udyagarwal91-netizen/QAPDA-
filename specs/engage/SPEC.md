# core/engage — Brand wallet, AI listing, WhatsApp

PRD 14.4, 15.4, 7. Decision 0024. Migration 0029. Switches: `engage.wallet`, `engage.ai`, `engage.whatsapp` (all off by default).

## What it does
- **Wallet:** a brand's prepaid credits. Brand owner or accounts recharge by UPI / card through the gateway (min ₹500).
  Balance = ledger account `wallet`. Low-balance warning below the rate card's alert level.
- **Rate card:** set by QAPDA staff (`engage.set_rates`); default description ₹5, attributes ₹3, model photo ₹20,
  background ₹10, WhatsApp 50p per message, alert below ₹200.
- **AI listing:** brand owner or catalogue manager picks a product and an action; the cost is shown first; refused if the
  wallet is short. Text actions run a built-in writer (stand-in); image actions are refunded until the AI model is connected.
- **WhatsApp campaigns:** QAPDA (free) or brand owner (paid per message) send to all shops or all customers; messages
  queue in `engage.outbox`. Shops cannot broadcast.
- **WhatsApp bot:** asks for location, then lists in-stock QAPDA goods and local shop goods near the customer, with the
  app link to order and pay.

## Interface (core/engage/src/index.ts)
`wallet`, `rates`, `recharge`, `testPay`, `aiRun`, `sendCampaign`, `botReply`, `setRates`, `costBefore`, `rechargeProblem`.

## Money (ledger)
- `wallet_recharge`: escrow_cash Dr / brand wallet Cr — on gateway capture (payments purpose `wallet`).
- `wallet_usage`: brand wallet Dr / QAPDA ai or whatsapp credits Cr.
- `reversal`: refund of a failed AI action.

## Screens
Brand Panel /wallet (balance, recharge, AI tool, campaign, history). Admin /engage (rate card, QAPDA campaign, campaigns,
outbox). Customer site /whatsapp (test chat).

## Not built yet
GST invoice on recharge; real AI model; WhatsApp provider sending, templates and opt-out; ordering inside WhatsApp chat.

## Sponsored placements (migration 0050, decision 0036)
- Brand owner: product + where (customer app / Store OS catalogue / both) + 1–60 days; charged per day from the wallet
  (`wallet_usage`, product `ads`, key `ad:<campaign>:<date>`); day 1 at once, later days by the 00:20 IST job.
- Wallet short on a day → campaign paused, nothing owed. Product not live at the 00:20 charge → paused the same way, nothing
  charged, not shown (0057, decision 0038). Stop any time: a placement stopped after today was paid keeps showing until
  midnight IST and is never charged again (0057). The same product cannot be started again that day (0058 S1: it would
  pay for today twice); it can from tomorrow.
- Views counted (`count_views`), never charged. Sponsored products listed first with a "Sponsored" label.
- Guards (0052): one running placement per product (the database refuses a second, even from two clicks at once). A day is
  charged only while the placement is running, only up to the days bought, and only for today (0054: never a past day,
  which was not shown, nor a future one). The job charges nothing while the switch `engage.ads` is off (nothing is shown then), and a run
  for any date other than today does nothing at all — it neither charges nor ends a placement (0055). A placement can be bought only while `engage.ads` is on for everyone: a brand switched on by itself
  (a per-organisation row) is refused, because customers would not see it (0056). After switching ads back on, today is
  charged (and shown) at the next 00:20 job, or at once if staff run the job. A view is skipped (not counted) if the placement is busy being billed or stopped, so the public never waits on
  money work. Lock order: product → campaign → wallet.
