# 0024 — Brand wallet, AI listing and WhatsApp, with test stand-ins (27 Nov 2026)

PRD 14.4 (AI wallet and credits), 15.4 (AI listing), 7 (WhatsApp hybrid catalogue, campaigns only by QAPDA / brands).
New module `core/engage` (database schema `engage`, migration 0029 — money code, fresh review before merge).

**Decisions (change with Param if needed).**
1. **Wallet** = prepaid credits per brand, held as the ledger account `wallet`. Recharge only through the payment gateway
   (minimum ₹500), posted `wallet_recharge` when the gateway confirms. Each action posts `wallet_usage` to QAPDA revenue
   (`qapda_ai_credits` or `qapda_whatsapp_credits`). A failed action is refunded at once by a reversal entry. The cost is shown
   before every action and the action is refused if the wallet is short — no overdraft.
2. **Rate card** (QAPDA sets, admin screen): description ₹5, attributes ₹3, model photo ₹20, background ₹10, WhatsApp
   message 50 paise; low-balance alert below ₹200. These are placeholders — Param to set real rates.
3. **GST invoice on recharge** is not generated yet (needs QAPDA's GSTIN and invoice series) — listed for Param.
4. **AI stand-in:** until the AI model is connected (`core/ai-gateway`), "write description" and "fill attributes" use a
   built-in writer from the product's own data; image actions are recorded as failed and refunded. The brand copies the
   text into the listing (nothing is changed automatically).
5. **WhatsApp:** campaigns can be sent only by QAPDA (free) or a brand owner (charged per message from the wallet) — shops
   cannot broadcast. Audiences: all approved shops, or all customers who bought online or at a QAPDA POS. Messages go to an
   outbox; the WhatsApp provider (BSP) will send from it once connected (`core/notify`). Opt-in / opt-out lists and
   templates approval come with the provider.
6. **Bot:** `engage.bot_reply(message, lat, lng)` answers from the same catalogue as the app (QAPDA goods first, then the
   shop's own) and sends the customer to the app link to pay — no cash, no ordering inside the chat yet. A test chat is on
   the customer site at /whatsapp.
