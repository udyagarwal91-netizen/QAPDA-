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
