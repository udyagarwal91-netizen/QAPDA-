/**
 * One function per money event in the PRD (Section 20.2). Each returns a balanced
 * journal entry. Nothing here touches the database: the ledger service stores the
 * result, and the database refuses unbalanced or edited entries.
 */
import { Paise, assertPaise, pctOf } from './money';
import { AccountRef, JournalEntry, entry } from './journal';
import { PieceTerms, DiscountSplit, splitBrandSale } from './pricing';

const Q = (kind: AccountRef['kind']): AccountRef => ({ kind });
const O = (kind: AccountRef['kind'], orgId: string): AccountRef => ({ kind, orgId });

interface Base {
  occurredAt: string;
  idempotencyKey: string;
  orderId?: string;
  pieceSerial?: string;
}

/** Franchisee pays his fee into the QAPDA escrow. */
export function franchiseeFeePaid(b: Base & { franchiseeId: string; amount: Paise }): JournalEntry {
  return entry({ ...b, kind: 'franchisee_fee_paid' }, [
    [Q('escrow_cash'), 'debit', b.amount],
    [O('franchisee_fee_held', b.franchiseeId), 'credit', b.amount],
  ]);
}

/** Day 30 at the retailer without a return: the brand is owed its full rate (PRD 18.1, 20.2). */
export function pieceDay30Close(b: Base & { brandId: string; franchiseeId: string; brandRate: Paise }): JournalEntry {
  return entry({ ...b, kind: 'piece_day30_close' }, [
    [O('stock_clearing', b.franchiseeId), 'debit', b.brandRate],
    [O('brand_payable', b.brandId), 'credit', b.brandRate],
  ]);
}

/** Customer pays online or to the rider's QAPDA UPI QR; held until the return window closes. */
export function customerPayment(b: Base & { gross: Paise; gatewayFee: Paise }): JournalEntry {
  return entry({ ...b, kind: 'customer_payment' }, [
    [Q('escrow_cash'), 'debit', b.gross - b.gatewayFee],
    [Q('gateway_fees'), 'debit', b.gatewayFee],
    [Q('collections_pending'), 'credit', b.gross],
  ]);
}

/** Online sale of a brand piece, posted when the customer's return window closes. Gateway fee borne by retailer. */
export function onlineSaleBrand(
  b: Base & { franchiseeId: string; terms: PieceTerms; discount?: DiscountSplit; gatewayFee: Paise },
): JournalEntry {
  const s = splitBrandSale(b.terms, b.discount);
  return entry({ ...b, kind: 'online_sale_brand' }, [
    [Q('collections_pending'), 'debit', s.sellingPrice],
    [O('stock_clearing', b.franchiseeId), 'credit', s.brandRate],
    [Q('qapda_b2b_margin'), 'credit', s.qapdaMargin],
    [Q('gateway_fees'), 'credit', b.gatewayFee],
    [O('franchisee_payable', b.franchiseeId), 'credit', s.retailerMargin - b.gatewayFee],
  ]);
}

/** POS sale of a brand piece paid by QAPDA UPI QR or card: money is already in escrow. */
export function posDigitalSaleBrand(
  b: Base & { franchiseeId: string; terms: PieceTerms; discount?: DiscountSplit; gatewayFee: Paise },
): JournalEntry {
  const s = splitBrandSale(b.terms, b.discount);
  return entry({ ...b, kind: 'pos_digital_sale_brand' }, [
    [Q('escrow_cash'), 'debit', s.sellingPrice - b.gatewayFee],
    [O('stock_clearing', b.franchiseeId), 'credit', s.brandRate],
    [Q('qapda_b2b_margin'), 'credit', s.qapdaMargin],
    [O('franchisee_payable', b.franchiseeId), 'credit', s.retailerMargin - b.gatewayFee],
  ]);
}

/** POS cash sale of a brand piece: retailer kept the cash and now owes brand rate + QAPDA margin. */
export function posCashSaleBrand(b: Base & { franchiseeId: string; terms: PieceTerms }): JournalEntry {
  const s = splitBrandSale(b.terms);
  return entry({ ...b, kind: 'pos_cash_sale_brand' }, [
    [O('franchisee_payable', b.franchiseeId), 'debit', s.brandRate + s.qapdaMargin],
    [O('stock_clearing', b.franchiseeId), 'credit', s.brandRate],
    [Q('qapda_b2b_margin'), 'credit', s.qapdaMargin],
  ]);
}

/** Stock audit: a piece not found, not sold through POS/online and not returned is treated as sold. */
export function stockAuditMissing(b: Base & { franchiseeId: string; terms: PieceTerms }): JournalEntry {
  const e = posCashSaleBrand(b);
  return { ...e, kind: 'stock_audit_missing' };
}

/** Online sale of the retailer's own product, after the return window. */
export function onlineSaleOwn(
  b: Base & { franchiseeId: string; price: Paise; serviceCharge: Paise; gatewayFee: Paise },
): JournalEntry {
  return entry({ ...b, kind: 'online_sale_own' }, [
    [Q('collections_pending'), 'debit', b.price],
    [Q('qapda_service_charge'), 'credit', b.serviceCharge],
    [Q('gateway_fees'), 'credit', b.gatewayFee],
    [O('franchisee_payable', b.franchiseeId), 'credit', b.price - b.serviceCharge - b.gatewayFee],
  ]);
}

/** Customer-paid delivery fee: to the rider and QAPDA if the QAPDA fleet delivered, to the retailer if his own boy did. */
export function deliveryFee(
  b: Base &
    ({ by: 'qapda_fleet'; riderId: string; fee: Paise; riderEarning: Paise } | { by: 'own_boy'; franchiseeId: string; fee: Paise }),
): JournalEntry {
  if (b.by === 'own_boy') {
    return entry({ ...b, kind: 'delivery_fee' }, [
      [Q('collections_pending'), 'debit', b.fee],
      [O('franchisee_payable', b.franchiseeId), 'credit', b.fee],
    ]);
  }
  const diff = b.fee - b.riderEarning;
  return entry({ ...b, kind: 'delivery_fee' }, [
    [Q('collections_pending'), 'debit', b.fee],
    [Q('qapda_delivery'), diff >= 0 ? 'credit' : 'debit', Math.abs(diff)],
    [O('rider_payable', b.riderId), 'credit', b.riderEarning],
  ]);
}

/** B2B reverse freight or B2C reverse pickup, borne by the franchisee. */
export function reverseFreight(b: Base & { franchiseeId: string; amount: Paise }): JournalEntry {
  return entry({ ...b, kind: 'reverse_freight' }, [
    [O('franchisee_payable', b.franchiseeId), 'debit', b.amount],
    [Q('qapda_logistics_recovery'), 'credit', b.amount],
  ]);
}

/** Territory referral share: from the franchisee who fulfilled to the home franchisee (PRD 19.6). */
export function referralShare(
  b: Base & { fulfillingId: string; homeId: string; sellingPrice: Paise; shareBps: number },
): JournalEntry {
  const amount = pctOf(b.sellingPrice, b.shareBps);
  return entry({ ...b, kind: 'referral_share' }, [
    [O('franchisee_payable', b.fulfillingId), 'debit', amount],
    [O('franchisee_payable', b.homeId), 'credit', amount],
  ]);
}

/** Refund: half the MRP of goods returned inside the 30-day window, never more than the fee held. */
export function feeRefund(b: Base & { franchiseeId: string; returnedMrp: Paise; feeHeld: Paise }): JournalEntry {
  assertPaise(b.returnedMrp, 'returnedMrp');
  const refund = Math.min(Math.floor(b.returnedMrp / 2), b.feeHeld);
  return entry({ ...b, kind: 'fee_refund' }, [
    [O('franchisee_fee_held', b.franchiseeId), 'debit', refund],
    [O('franchisee_payable', b.franchiseeId), 'credit', refund],
  ]);
}

export function walletRecharge(b: Base & { orgId: string; amount: Paise }): JournalEntry {
  return entry({ ...b, kind: 'wallet_recharge' }, [
    [Q('escrow_cash'), 'debit', b.amount],
    [O('wallet', b.orgId), 'credit', b.amount],
  ]);
}

export function walletUsage(
  b: Base & { orgId: string; amount: Paise; product: 'ai' | 'whatsapp' | 'ads' },
): JournalEntry {
  const rev = b.product === 'ai' ? 'qapda_ai_credits' : b.product === 'whatsapp' ? 'qapda_whatsapp_credits' : 'qapda_ads';
  return entry({ ...b, kind: 'wallet_usage' }, [
    [O('wallet', b.orgId), 'debit', b.amount],
    [Q(rev), 'credit', b.amount],
  ]);
}
