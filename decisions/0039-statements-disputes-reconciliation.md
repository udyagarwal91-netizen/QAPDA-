# 0039 — Statements line by line, 7-day disputes with a hold, daily reconciliation (28 Nov 2026)

PRD 20.5. Migration 0060 (money code: adds a hold to start_payout and recover_due; fresh review before merge).

1. **Statement lines.** Every weekly statement opens line by line: each ledger line of that party since its previous
   statement, with order and piece serial. Shops (Store OS → My money) and brands (Brand Panel → Settlements) can download
   it as CSV. Sending it on WhatsApp comes with the WhatsApp provider.
2. **Disputes.** The shop owner or brand owner / accounts can dispute a statement within **7 days of the weekly run**;
   after that it is locked. While a dispute is open the statement is **held**: no payout is started and no due is
   recovered from the fee. QAPDA decides from the scan log with a written note; any money correction is a separate
   reversing entry. (PRD: "decided by QAPDA admin … within 7 days" — the 7-day target for QAPDA is shown, not enforced.)
3. **Reconciliation.** Admin → Reconciliation: for a day, every captured gateway payment and whether the ledger entry
   it must produce exists; mismatches are listed. Razorpay's own settlement report and rider UPI collections join this
   when Razorpay is connected.

Not built (needs Param / accounts): GST invoices for QAPDA's own margin, commissions and delivery fees (needs QAPDA's
GSTIN and invoice series); TCS / TDS lines (rates to confirm with the CA, PRD 20.5); rolling reserve for new or
high-return retailers ("optional" in the PRD — needs Param's rule).
