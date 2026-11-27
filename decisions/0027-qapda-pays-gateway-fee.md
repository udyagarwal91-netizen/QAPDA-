# 0027 — QAPDA pays the payment-gateway fee (27 Nov 2026)

**Param's decision (27 Nov 2026, in this session):** "QAPDA pays and adjusts it in its margin and keeps the margin
accordingly."

- QAPDA pays the gateway fee (~2%) on **every** payment: online orders, POS UPI / card sales, refills, dues, wallet
  top-ups. The shop or brand is credited the full amount (online: price less QAPDA's cut / service charge).
- QAPDA covers the fee from its own margin and sets its cut / margins with that in mind. No cut was changed by this
  decision (15% online cut, 5% service charge stay as set).
- Code: migration 0036 (`pos.payment_captured`, `b2c.settle_due`), 0035 (refill / due / wallet fee booked as QAPDA's
  cost); core/ledger `posDigitalPayment`, `onlineSale`, `splitOnlineSale`. PRD 17.3, 19.3, 20.1–20.2 and CLAUDE.md
  updated. Money code: needs a fresh review before merge.
