# Inventory & QR — plain-English test script (Stage 2, for Param)

1. Generate a block of 20,000 serials. All unique, all 10 characters, none with 0, O, 1 or I.
2. Type a serial with one wrong character. The system says it is not a valid serial.
3. Type a serial in lower case with a dash in the middle. It is accepted.
4. Scan a piece QR from a phone camera link. It opens as a piece; a box QR opens as a box.
5. A QR link from any other website is refused.
6. Piece received on 1 Nov 10:00. Return on 30 Nov 09:00 → allowed. Return on 1 Dec 10:00 → refused (past 30 days).
7. Return a piece with a damaged QR → refused: "QR missing or damaged".
8. Retailer F2 tries to return F1's piece → refused.
9. On day 25 the retailer is alerted; on day 30 the piece closes.
10. Pack a box needing 2 White M + 1 Black M. Scan the same piece twice, an extra Black M and a Loria piece →
    box cannot close; shows 1 White M short, 1 Black M over, 1 wrong item, 1 duplicate.

## B2B core slice (stickers, offline scans, receive by box, return boxing)

11. Print 3 stickers: by default three 50 × 25 mm roll stickers come out. Print 30 on A4: two sheets come out. Each sticker shows the QR, "MRP Rs. 499", "(Incl. of all taxes)",
    the SKU, colour and size, and the serial as "ABCDE FGHJK". Scan any sticker with a phone camera: it opens that piece.
12. Type a sticker's serial by hand with the space. It is accepted as the same piece.
13. Try to print a run with the same serial twice, or with no SKU. Printing is refused and the problem is listed.
14. Print a box label for box 2 of 5 with 24 pieces. It shows "BOX 2 OF 5", the order, 24 pieces, brand, retailer,
    and all 24 piece serials. With 300 pieces the list continues on a second page. Ask for box 6 of 5 → refused.
15. Turn the phone's internet off. Scan 5 pieces at the counter. Close and reopen the app: 5 scans still waiting.
    Scan the same piece twice in a row → "was just scanned". Turn internet on: all 5 are sent; none counted twice.
16. One of those pieces was already sold. It comes back as rejected with the reason, and stays visible on the phone.
17. Retailer F1 scans a box addressed to him: every piece is received and its 30-day clock starts now.
    Scan it again → "Box already received". Retailer F2 scans F1's box → "addressed to another retailer"; brand and admin alerted.
18. F1 says one piece is missing from the box. That piece is not added to his stock; admin and the brand are told.
    An order of 3 boxes where only 2 were received → the third box is shown to admin and the brand as missing.
19. Spot check: scan a piece from a different box → flagged as not in this box.
20. F1 packs a return box with: a good piece, a piece with a torn QR, a piece received 50 days ago, F2's piece,
    and the same piece twice. Box cannot be sealed; each refused piece shows its reason; F2's piece is flagged to admin.
    Remove them → box seals. Pieces from two brands in one box are accepted.
21. The brand opens the return box and one packed piece is missing → shown as missing.
22. All of the above are off until QAPDA turns the switch on, for everyone or for one pilot retailer.

## Step 6 — Brand Panel stickers and packing station (tested live 26 Nov 2026)

23. Brand Panel → Stickers. Choose a live SKU, 8 pieces, roll. A PDF downloads with 8 stickers; scan one with a phone: it opens that piece.
24. Choose an SKU whose MRP is not yet approved → refused. Ask for 0 or 3000 → refused.
25. Void one sticker with a reason. Try to pack it later → "voided".
26. Orders → open a paid order → Open the packing station. The screen lists each box to pack with its exact contents.
27. Start box 1. Scan pieces with the laptop camera (or type the serial). Hold one piece in front of the camera for 5 seconds → counted once.
28. Scan a piece twice by hand → "scanned twice". Scan a piece of the wrong size → shown as wrong; Seal stays off.
29. Fix the box → Seal turns on. Seal → box label PDF downloads: "BOX 1 OF 8", order, pieces, from brand, to shop, every serial.
    Scan the label's QR → it opens that box.
30. Try Dispatch with boxes still to pack → "N box(es) still to pack".
31. Seal all boxes → Dispatch. The shop's Store OS → My orders shows "On the way".
32. QAPDA cancels a brand's part before dispatch → its sealed boxes are unpacked, the pieces are the brand's stock again.
