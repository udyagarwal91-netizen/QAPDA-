# 0029 — Online rates locked on the order; second approval for large payouts (27 Nov 2026)

Money review S6 and S7, both written in the PRD (17.2 "Rates are locked on each order when it is placed"; 20.5 / 23
"Payouts above a set threshold need a second approver"). Migration 0039. Money code: fresh review before merge.

1. **Locked rates:** each online order stores QAPDA's cut (the shop's agreed cut at the time), the own-goods service
   charge and the rider's pay when it is placed. Settlement uses them. If the order moves to another shop (timer /
   decline), it takes that shop's agreed cut.
2. **Second approval:** a payout above the threshold needs one QAPDA staff member to press "Approve" and a different one
   to record the payment (bank reference). **Threshold ₹50,000 by default** — a QAPDA admin can change it
   (`settle.set_approval_threshold`). **Param to confirm the amount.** Large refunds (PRD 23) are not covered yet: exit
   refunds post when the brand inspects the box and are capped by the free fee.
