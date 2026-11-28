# 0011 — Receive by box (26 Nov 2026)

**Context.** PRD 16.3 and 16.7: the shop scans the box label; one scan receives every piece; a box at the wrong shop is
refused and raised; a box missing from a multi-box order is raised; admin decides problems within 7 days (PRD 20).
The PRD does not say how a shop reports pieces missing from a box, or who in the shop may receive.

**Decisions (built on the safest reading; change with Param if needed).**
1. Who receives: the shop owner and the cashier (PRD: "retailer (or staff)").
2. Missing pieces: the shop presses "Something is missing" and scans every piece it has; the pieces not scanned are
   reported missing. They are not added to the shop's stock (no 30-day clock) and stay "on the way" until QAPDA decides.
   Typing a count was rejected: it cannot say which serial is missing.
3. Boxes not come: once at least one box of a brand's part has been received, the shop can report "the other boxes have
   not come" (once while open). Late boxes can still be received.
4. Wrong shop: the scan is refused, logged, and raised once per shop and box; that shop sees nothing inside the box.
5. Problems are recorded (`orders.discrepancies`) and shown to the shop, the brand and QAPDA. **Deciding them, and any
   money that follows, is not built** — it comes with returns and settlement (money code, separate review).
6. A brand's part becomes "Received" when all its boxes are received, even if pieces were reported missing.
7. Store OS web version reads QR codes with the browser camera; the installable app will use the native camera.
