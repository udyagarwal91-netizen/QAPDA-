# 0033 — "Start payout" before the bank transfer (27 Nov 2026)

Money review of 0037, finding F2 (docs/reviews/money-review-pr2.md). No new business rule. Migration 0044 (money code).
The reviewer's own fix for F1 is migration 0043 (renumbered from its branch).

Payouts now have two steps in Admin → Settlements:
1. **Start payout** (before the bank transfer): the shop's balance must still cover it (and any other started payout);
   the money is then held for the payout — the shop cannot spend it on a refill from its balance. Payouts above the
   approval threshold need the approval of one staff member and are started by a different one (decision 0029).
2. **Mark paid** (after the transfer): records the bank reference (UTR). Only a started payout can be marked paid.
"Cancel statement" releases a started payout if the transfer did not happen. A weekly run does not issue a new payout
for money already started. This matches how RazorpayX payouts work (initiate, then confirm).
