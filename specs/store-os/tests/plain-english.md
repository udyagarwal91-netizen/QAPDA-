# Store OS — joining and fee — plain-English test script (for Param)

Open https://qapda-store-os.vercel.app on your phone. Test numbers use code **246810**.
QAPDA Admin: https://qapda-admin.vercel.app with **90000 00001**.

1. **New shop**: log in with 90000 00007 (or 00008, 00009, 00012, 00014, 00015). Tap "Register my shop" → set up the
   authenticator app first (shop owners handle money) → fill shop name, GST, PAN (must match GST), authorised person,
   address, add the GST certificate and PAN card → Submit. Home shows "QAPDA checks your KYC".
2. In Admin → Approvals, approve the shop.
3. **Pay the fee**: in the shop app, "Pay the franchisee fee" → choose a tier (₹10,000 → goods worth ₹20,000 at MRP) →
   QAPDA's bank details are shown (in testing: "QAPDA TEST ACCOUNT - DO NOT PAY" — do not send money) → enter a bank
   reference (any 8–22 letters/digits in testing) → "Send to QAPDA". Home shows "QAPDA is checking your payment".
   A wrong-looking UTR, a future date, or a UTR already used is refused.
4. In Admin → Fee payments, find the payment by UTR → "Confirm — money received" (or Reject with a reason the shop sees).
5. The shop app now shows **Your purchase limit ₹20,000**. "Upgrade my tier" → ₹50,000 tier asks for only the ₹40,000 difference.
6. Demo Shop (90000 00005) is already approved and has paid ₹10,000 in testing.
