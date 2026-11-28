# 0035 — Fee stays reserved for Replace credit not yet spent (27 Nov 2026)

**Param's answer to money review K1 ("Second review of 0047"): "A".** Migration 0049 (money code; fresh review before merge).

When fee-funded slow pieces are accepted back for Replace, their brand cost stays reserved in the fee until the shop
orders the replacement (the order then holds the reserve). Replacements use left-over refill money first, as day 30
does. When the shop starts an exit (any exit return) or has exited, the unspent credit is released — unused credit is
not refunded (decision 0034 §3); the fee then pays only what the exit rules say. This stops a due recovery from taking
fee money a replacement will need at day 30.
