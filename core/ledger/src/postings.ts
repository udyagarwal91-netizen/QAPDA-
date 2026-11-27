/**
 * One function per money event (PRD Section 20.2, franchisee model as clarified 20 Nov 2026).
 * Each returns a balanced journal entry. Nothing here touches the database: the ledger
 * service stores the result, and the database refuses unbalanced or edited entries.
 *
 * Shop (POS) cash sales post nothing: the retailer keeps his cash, and the scan only moves stock.
 */
import { Paise, Bps, assertPaise, pctOf } from './money';
import { AccountRef, JournalEntry, entry } from './journal';
import { refillPrice, splitOnlineSale, DEFAULT_REFILL_MARGIN_BPS } from './pricing';

const Q = (kind: AccountRef['kind']): AccountRef => ({ kind });
const O = (kind: AccountRef['kind'], orgId: string): AccountRef => ({ kind, orgId });

interface Base {
  occurredAt: string;
  idempotencyKey: string;
  orderId?: string;
  pieceSerial?: string;
}

/** Step 1 — franchisee pays his fee; it unlocks goods worth twice the fee at MRP. */
export function franchiseeFeePaid(b: Base & { franchiseeId: string; amount: Paise }): JournalEntry {
  return entry({ ...b, kind: 'franchisee_fee_paid' }, [
    [Q('escrow_cash'), 'debit', b.amount],
    [O('franchisee_fee_held', b.franchiseeId), 'credit', b.amount],
  ]);
}

/**
 * A piece passes day 30 at the retailer without being returned: the brand is owed its full rate.
 * For first-stock pieces (and their replacements) this is paid out of the fee (PRD 17.1: "brands are paid for it out of
 * the fee"); for refilled pieces, out of the refill payment already made (stock clearing).
 */
export function pieceDay30Close(b: Base & { brandId: string; franchiseeId: string; brandRate: Paise; paidFrom?: 'refill' | 'fee' }): JournalEntry {
  return entry({ ...b, kind: 'piece_day30_close' }, [
    [O(b.paidFrom === 'fee' ? 'franchisee_fee_held' : 'stock_clearing', b.franchiseeId), 'debit', b.brandRate],
    [O('brand_payable', b.brandId), 'credit', b.brandRate],
  ]);
}

export interface RefillLine {
  mrp: Paise;
  brandRate: Paise;
  qty: number;
}

/**
 * Step 2 — refill order. The retailer pays MRP minus his refill margin; QAPDA keeps
 * refill price minus brand rate. Paid by UPI, or from his online-sales balance with QAPDA.
 */
export function refillPaid(
  b: Base & { franchiseeId: string; lines: RefillLine[]; marginBps?: Bps; paidFrom: 'payment' | 'balance' },
): JournalEntry & { totals: { mrp: Paise; pay: Paise; brand: Paise; qapda: Paise } } {
  let mrp = 0, pay = 0, brand = 0, qapda = 0;
  for (const l of b.lines) {
    if (!Number.isInteger(l.qty) || l.qty <= 0) throw new Error('refill quantity must be a whole number above zero');
    const r = refillPrice(l.mrp, l.brandRate, b.marginBps ?? DEFAULT_REFILL_MARGIN_BPS);
    mrp += l.mrp * l.qty;
    pay += r.refillPrice * l.qty;
    brand += r.brandRate * l.qty;
    qapda += r.qapdaShare * l.qty;
  }
  // QAPDA's share is refill price − brand rate; when a margin above the brand-rate floor makes it negative, QAPDA funds
  // the gap (decision 0007): the margin account is debited instead of credited. The brand always gets its full rate.
  const e = entry({ ...b, kind: 'refill_paid' }, [
    [b.paidFrom === 'payment' ? Q('escrow_cash') : O('franchisee_payable', b.franchiseeId), 'debit', pay],
    ...(qapda < 0 ? [[Q('qapda_b2b_margin'), 'debit', -qapda] as [AccountRef, 'debit' | 'credit', Paise]] : []),
    [O('stock_clearing', b.franchiseeId), 'credit', brand],
    ...(qapda > 0 ? [[Q('qapda_b2b_margin'), 'credit', qapda] as [AccountRef, 'debit' | 'credit', Paise]] : []),
  ]);
  return { ...e, totals: { mrp, pay, brand, qapda } };
}

/**
 * A paid refill (or one brand's part of it) is cancelled before dispatch: the shop gets its money back in its balance
 * with QAPDA (paid out in the weekly settlement), and the brand cost and QAPDA's share are undone.
 */
export function refillCancelled(b: Base & { franchiseeId: string; pay: Paise; brand: Paise }): JournalEntry {
  const qapda = b.pay - b.brand;
  return entry({ ...b, kind: 'refill_cancelled' }, [
    [O('stock_clearing', b.franchiseeId), 'debit', b.brand],
    ...(qapda > 0 ? [[Q('qapda_b2b_margin'), 'debit', qapda] as [AccountRef, 'debit' | 'credit', Paise]] : []),
    [O('franchisee_payable', b.franchiseeId), 'credit', b.pay],
    ...(qapda < 0 ? [[Q('qapda_b2b_margin'), 'credit', -qapda] as [AccountRef, 'debit' | 'credit', Paise]] : []),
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

/**
 * Online sale, posted when the customer's return window closes. QAPDA keeps its agreed cut
 * (brand goods) or service charge (retailer's own goods); the retailer gets the balance. The gateway fee was booked as
 * QAPDA's cost when the customer paid (customerPayment) — QAPDA pays it (decision 0027).
 */
export function onlineSale(
  b: Base & { franchiseeId: string; goods: 'brand' | 'own'; sellingPrice: Paise; cutBps: Bps; gatewayFee: Paise },
): JournalEntry {
  const s = splitOnlineSale(b.sellingPrice, b.cutBps, b.gatewayFee);
  return entry({ ...b, kind: 'online_sale' }, [
    [Q('collections_pending'), 'debit', s.sellingPrice],
    [Q(b.goods === 'brand' ? 'qapda_online_cut' : 'qapda_service_charge'), 'credit', s.qapdaCut],
    [O('franchisee_payable', b.franchiseeId), 'credit', s.toRetailer],
  ]);
}

/** Shop sale paid on the QAPDA UPI QR or card: the full amount is passed to the retailer; QAPDA pays the gateway fee (decision 0027). */
export function posDigitalPayment(b: Base & { franchiseeId: string; amount: Paise; gatewayFee: Paise }): JournalEntry {
  return entry({ ...b, kind: 'pos_digital_payment' }, [
    [Q('escrow_cash'), 'debit', b.amount - b.gatewayFee],
    ...(b.gatewayFee > 0 ? [[Q('gateway_fees'), 'debit', b.gatewayFee] as [AccountRef, 'debit' | 'credit', Paise]] : []),
    [O('franchisee_payable', b.franchiseeId), 'credit', b.amount],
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
    [Q('qapda_delivery'), 'credit', diff],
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

/**
 * Step 4 — refund: half the MRP of fee-funded goods returned (all goods returned → full fee), never more than the free fee:
 * the fee held less the brand cost still reserved for the shop's other open fee-funded pieces (decision 0028).
 */
export function feeRefund(b: Base & { franchiseeId: string; returnedMrp: Paise; feeHeld: Paise; feeReserved?: Paise }): JournalEntry {
  assertPaise(b.returnedMrp, 'returnedMrp');
  const refund = Math.min(Math.floor(b.returnedMrp / 2), Math.max(b.feeHeld - (b.feeReserved ?? 0), 0));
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

/** Gateway fee kept by the gateway on a refill, due or wallet payment (those postings record the full amount in escrow). QAPDA bears it. */
export function gatewayFee(b: Base & { amount: Paise }): JournalEntry {
  return entry({ ...b, kind: 'gateway_fee' }, [
    [Q('gateway_fees'), 'debit', b.amount],
    [Q('escrow_cash'), 'credit', b.amount],
  ]);
}

/** A refilled piece returned on exit: the shop gets back the refill price it paid; the refill posting is reversed (decision 0028). */
export function refillReturned(b: Base & { franchiseeId: string; refillPrice: Paise; brandRate: Paise }): JournalEntry {
  const share = b.refillPrice - b.brandRate;
  return entry({ ...b, kind: 'reversal' }, [
    [O('franchisee_payable', b.franchiseeId), 'credit', b.refillPrice],
    [O('stock_clearing', b.franchiseeId), 'debit', b.brandRate],
    ...(share > 0 ? [[Q('qapda_b2b_margin'), 'debit', share] as [AccountRef, 'debit' | 'credit', Paise]] : []),
    ...(share < 0 ? [[Q('qapda_b2b_margin'), 'credit', -share] as [AccountRef, 'debit' | 'credit', Paise]] : []),
  ]);
}
