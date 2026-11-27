# 0034 — Fee reserve until the return period ends; exit pays back only the fee for replacements (27 Nov 2026)

**Param's answers (27 Nov 2026), to the money review of 0045 (docs/reviews/money-review-pr2.md, "Review of 0045").**
No code change: migrations 0045 and 0047 already behave this way.

1. **Fee reserve (G2 confirmed).** "Fee is held back till the return period." The fee stays reserved for every
   fee-funded piece until its 30-day return period has passed. This includes goods ordered or on the way, whose
   30 days have not started yet (0045, 0047).
2. **Replacement of a refill piece on exit.** "Since the replacement is within the purchasing limit of the deposit,
   when a shop leaves, he will get only the deposit amount." This is Param's final rule.
   - A replacement piece returned on exit is refunded like any fee-funded piece: half its MRP, from the free fee.
     The refill price of the original refill piece is **not** refunded.
   - The refill money left over from that refill piece stays with QAPDA: the brand cost in stock clearing, plus
     QAPDA's share.
3. **Unused replace credit on exit.** "If they leave before ordering a replacement or a refill, the shop will get only
   the fee." Unused replace credit is not refunded. The left-over refill money stays with QAPDA.

Unchanged: a refill piece itself, returned on exit within 30 days, still gets back the refill price paid (0028 §2,
"A"). Fee-funded pieces still get half their MRP. The fee never goes negative.

4. **Second approval for large payouts: keep it, no cap.** "Keep the second approval, no cap." Payouts above the
   approval threshold still need a second staff member (PRD 20.5, decisions 0029 and 0033). There is no ceiling on
   how high an admin may set the threshold. Every change to it is audited. This closes note 4 of the review of
   0038–0044. No code change.
