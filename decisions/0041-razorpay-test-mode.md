# 0041 — Razorpay connected in test mode (28 Nov 2026)

Param supplied Razorpay **test** keys. They are stored only as Supabase Edge Function secrets on the QA project; apps
and git never hold them. Payment is confirmed only on the server: Razorpay's signature is checked and the payment is
fetched from Razorpay (order, amount, INR) before `payments.capture` runs. Live keys are not used until production, after a
full test. Because the test key and secret were shared in chat, Param should regenerate the test secret before go-live.
No business rule changes; QAPDA still pays every gateway fee (0027). Migration 0064 is money code: fresh review before merge.
