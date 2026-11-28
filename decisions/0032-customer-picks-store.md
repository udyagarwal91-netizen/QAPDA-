# 0032 — The customer can pick a store (27 Nov 2026)

PRD 19.6: "If a customer deliberately picks a specific store from 'nearby stores', that choice is respected." Migration
0042. No money. (The referral part of that sentence was removed — decision 0028.)

- The cart offers "Nearest store that has everything (fastest)" (default routing: home shop first, then nearest) or a
  named nearby store with its distance. Shown when more than one store is near and the cart has no shop's own products
  (those can only come from their own shop anyway).
- If the picked store does not have every item, the order is refused with a clear message — it is not quietly sent to
  another store. The 5-minute acceptance timer still applies after it is placed (decision 0025): if the picked store
  does not accept, the order moves to the next store with stock like any other order.
