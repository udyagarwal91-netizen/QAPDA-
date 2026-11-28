# Changelog — admin

## 28 Nov 2026 — Unmatched Razorpay money on Reconciliation (review 0065, S5)
- Reconciliation lists Razorpay payments taken for a QAPDA payment already cancelled or paid (payments.unmatched, staff only). Read-only until Param decides refunds (Q2).

## 0.2.0 — 2026-11-25
- Step 3: Approvals (list, application detail, documents through 5-minute links with every view logged, approve /
  reject with note), MRP approvals (grouped by product, competitor references, approve as proposed or at QAPDA's
  MRP, reject with note), Rate settings (refill margin by level, warning above 50%, remove override, change log),
  Fee tiers (add, retire; limit 2 × fee). Each screen behind its own switch (`admin.*`).

## 0.1.0 — 2026-11-25
- Step 2: login with authenticator (staff only), My account.

## 0.3.0 — 2026-11-25
- Fee payments screen: payments waiting (amount, UTR, date, tier), confirm / reject with reason, QAPDA bank details.

## 0.4.0 — 2026-11-26
- Orders & discrepancies: all B2B orders by brand part, share of the limit, cancel a part with a reason.

## 0.5.0 — 2026-11-26
- Orders: "Receiving problems" — open problems with brand, shop, boxes, pieces and a decide-by date (7 days). Deciding comes later.

## 0.6.0 — 2026-11-26
- Payments: payment gateway setting (off / test / Razorpay live, fee %) and the latest gateway payments.

## 0.7.0 — 2026-11-27
- Payments: reverse freight per return box. Orders: return-box problems listed with receiving problems.

## 0.8.0 — 2026-11-27
- Settlement runs: run day-30 close, run weekly settlement, statements per run, Mark paid (UTR), Recover from fee.

## 0.9.0 — 2026-11-27
- Riders & online orders: add riders (they log in at /fleet), online order counts, settle delivered orders now.

## 0.10.0 — 2026-11-27
- Orders: decide each receiving / return problem (to the shop, to the brand, written off, no change) with a reason.
  Stock age and Audit log screens. Migration 0024, decision 0019.

## 0.11.0 — 2026-11-27
- Riders & online orders: approve / reject shop products for online; approve / reject customer returns.

## 0.12.0 — 2026-11-27
- Prices & territories: offers (all / category / brand, dates, stop), shop territories, shop requests (accept / counter / reject).

## Wallet, AI & WhatsApp — 2026-11-27
- Migration 0029: new Wallet, AI & WhatsApp screen (/engage): rate card, QAPDA campaigns, outbox. Decision 0024.

## Timer, suggestions, summary, photos — 2026-11-27
- Riders: orders no shop accepted, acceptance rate per shop, return photos. Migration 0032, decision 0025.

## Offline billing — 2026-11-27
- New Offline bills screen: bills that could not be recorded as made; close with a note. Migration 0033, decision 0026.

## Quality watch — 2026-11-27
- Riders: quality watch per shop product sold online (rating, complaints), suggest price, pause / resume. Migration 0040, decision 0030.

## Overdue disputes — 2026-11-28
- Settlements: a dispute open for more than 7 days is marked "Over 7 days — decide now" (PRD 20.5; review of 0063, Q1).
