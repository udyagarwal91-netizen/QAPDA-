# core/ledger — specification

Source of truth for money. Implements PRD Sections 17 (price structure), 18 (franchisee fee),
20 (settlement engine) and Architecture Section 7.

## Rules
- All amounts are whole paise; percentages are basis points (1% = 100).
- Price layers per brand piece: brand rate (≤ 50% of MRP) + QAPDA margin (10% of MRP default)
  = refill rate; retailer margin = selling price − refill rate.
- Discounts never reduce the brand rate. A QAPDA campaign may not take the retailer below 20% of MRP.
  The retailer may give more away by choice.
- Every entry balances (debits = credits). Entries are never edited or deleted; mistakes are reversed.
- Every entry carries an idempotency key; the same event can never be posted twice.

## Events (one function each in `src/postings.ts`)
| Event | Function | Effect |
|---|---|---|
| Franchisee fee paid | `franchiseeFeePaid` | Cash into escrow; fee held for the franchisee |
| Piece passes day 30 | `pieceDay30Close` | Brand owed its full rate |
| Customer pays (online / rider QR) | `customerPayment` | Held as pending until the return window closes |
| Online sale, brand piece | `onlineSaleBrand` | Brand cost recovered, QAPDA margin earned, retailer credited margin less gateway fee |
| POS sale by QAPDA UPI / card | `posDigitalSaleBrand` | Same split, money already in escrow |
| POS cash sale | `posCashSaleBrand` | Retailer owes brand rate + QAPDA margin |
| Stock audit — piece missing | `stockAuditMissing` | Charged like a cash sale |
| Online sale, own product | `onlineSaleOwn` | Retailer credited price less service charge and gateway fee |
| Delivery fee | `deliveryFee` | To retailer (own boy) or rider + QAPDA (QAPDA fleet) |
| Reverse freight / reverse pickup | `reverseFreight` | Charged to franchisee |
| Territory referral | `referralShare` | % of selling price from fulfilling to home franchisee |
| Refund on exit (within 30 days) | `feeRefund` | Half the MRP of goods returned, capped at fee held |
| Wallet recharge / usage | `walletRecharge`, `walletUsage` | Credits for AI, WhatsApp, ads |

## Weekly settlement (`src/settlement.ts`)
1. Take all entries up to the cutoff (sales are posted only after their return window).
2. Positive brand / franchisee / rider balances → payouts; above the threshold → second approval.
3. Negative franchisee balance → due in 3 days.
4. Unpaid after 3 days → recovered from the franchisee fee; Refill blocked.

## Open points for Param
- Refill stays blocked after a due is recovered from the fee, until the retailer is back in credit.
  Confirm whether it should also require the fee to be topped back up to the tier amount.
- Exit after day 30 (fee adjusted against stock kept, no cash refund) is built in the Shop slice.
