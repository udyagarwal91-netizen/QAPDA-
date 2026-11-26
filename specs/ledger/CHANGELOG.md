# Changelog — ledger

## 0.1.0 — 2026-11-20
- First version (Foundation phase). See SPEC.md.

## 2026-11-26 — migration 0017 (money code, review before merge)
- `ledger.post_entry`: posts a balanced entry once per idempotency key, creating accounts as needed; only database functions call it.
- Fix: the balance check runs with full rights, so an entry posted during a shop's action is checked against all its lines.
- First use: `pos_digital_payment` (core/ledger `posDigitalPayment`) on a captured shop UPI / card sale.
