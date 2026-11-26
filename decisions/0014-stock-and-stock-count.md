# 0014 — Shop stock and the stock count (26 Nov 2026)

PRD 19.5: monthly stock audit — pieces not found, not sold, not returned are treated as sold (no longer returnable;
count toward the next refill); day-25 alert, day-30 close. PRD 20.2: a missing piece posts no money.

**Decisions where the PRD is silent (built on the safest reading; change with Param if needed).**
1. **Days are counted from receipt in whole days**; "closing" = day 25 to 29 (shown on Home and Stock), "past 30 days" =
   no longer returnable. The automatic day-30 close and the brand's payable come with settlement (money code, later).
2. **The count covers brand pieces only**; own products are counted in My products.
3. **Anyone in the shop can count; only the owner can finish**, after seeing the list of pieces not found and confirming.
   Stopping a count changes nothing.
4. Missing is worked out **when the owner finishes**: pieces still in stock and not scanned (a piece sold during the count
   is simply no longer in stock).
5. A piece that belongs to someone else is refused, logged and recorded in the audit log for QAPDA (PRD 16.7).
6. "Count due" when the last finished count is 30 days old or there has never been one. No blocking yet — whether an
   overdue count should block refills is for Param to decide.
