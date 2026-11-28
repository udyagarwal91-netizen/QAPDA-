import { Paise, assertPaise } from './money';

/**
 * Account kinds. Party accounts (brand, franchisee, rider) are what QAPDA owes
 * that party: a credit increases it, a debit reduces it (negative = they owe QAPDA).
 */
export type AccountKind =
  | 'brand_payable'
  | 'franchisee_payable'
  | 'rider_payable'
  | 'franchisee_fee_held'
  | 'wallet' // prepaid credits of a brand or franchisee
  | 'escrow_cash' // money in the Razorpay Route escrow
  | 'collections_pending' // customer money held until the return window closes
  | 'stock_clearing' // brand cost of stock at a franchisee: debited at day 30, credited by refill payments
  | 'gateway_fees'
  | 'qapda_b2b_margin' // refill price minus brand rate
  | 'qapda_online_cut' // agreed cut on online sales of brand goods
  | 'qapda_service_charge'
  | 'qapda_delivery'
  | 'qapda_logistics_recovery'
  | 'qapda_ai_credits'
  | 'qapda_whatsapp_credits'
  | 'qapda_ads';

export interface AccountRef {
  kind: AccountKind;
  /** Organisation that owns the account; omitted for QAPDA's own accounts. */
  orgId?: string;
}

export interface Line {
  account: AccountRef;
  side: 'debit' | 'credit';
  paise: Paise;
}

export type EntryKind =
  | 'franchisee_fee_paid'
  | 'piece_day30_close'
  | 'refill_paid'
  | 'refill_cancelled'
  | 'customer_payment'
  | 'online_sale'
  | 'pos_digital_payment'
  | 'delivery_fee'
  | 'reverse_freight'
  | 'referral_share'
  | 'fee_refund'
  | 'wallet_recharge'
  | 'wallet_usage'
  | 'gateway_fee'
  | 'payout'
  | 'due_collected'
  | 'due_recovered_from_fee'
  | 'reversal';

export interface JournalEntry {
  kind: EntryKind;
  occurredAt: string; // ISO timestamp
  /** Makes webhook / job retries safe: the same key is never posted twice. */
  idempotencyKey: string;
  orderId?: string;
  pieceSerial?: string;
  note?: string;
  lines: Line[];
}

export function accountKey(a: AccountRef): string {
  return `${a.kind}:${a.orgId ?? 'qapda'}`;
}

/** Throws unless the entry balances and every line is a positive whole-paise amount. */
export function assertBalanced(e: JournalEntry): JournalEntry {
  if (e.lines.length < 2) throw new Error(`${e.kind}: an entry needs at least two lines`);
  let dr = 0;
  let cr = 0;
  for (const l of e.lines) {
    assertPaise(l.paise, `${e.kind} line`);
    if (l.paise <= 0) throw new Error(`${e.kind}: line amounts must be positive`);
    if (l.side === 'debit') dr += l.paise;
    else cr += l.paise;
  }
  if (dr !== cr) throw new Error(`${e.kind}: debits ${dr} ≠ credits ${cr}`);
  return e;
}

/**
 * Builds an entry, dropping zero lines. A negative amount flips to the other side
 * (e.g. a retailer whose voluntary discount exceeds his margin is debited, not credited).
 */
export function entry(
  base: Omit<JournalEntry, 'lines'>,
  parts: Array<[AccountRef, 'debit' | 'credit', Paise]>,
): JournalEntry {
  const flip = (s: 'debit' | 'credit') => (s === 'debit' ? 'credit' : 'debit');
  const lines: Line[] = parts
    .filter(([, , p]) => p !== 0)
    .map(([account, side, paise]) => (paise < 0 ? { account, side: flip(side), paise: -paise } : { account, side, paise }));
  return assertBalanced({ ...base, lines });
}

/** Reversal of an entry: same lines, sides swapped. Mistakes are fixed this way, never by editing. */
export function reverse(e: JournalEntry, occurredAt: string, idempotencyKey: string, note: string): JournalEntry {
  return assertBalanced({
    kind: 'reversal',
    occurredAt,
    idempotencyKey,
    orderId: e.orderId,
    pieceSerial: e.pieceSerial,
    note: `Reverses ${e.idempotencyKey}: ${note}`,
    lines: e.lines.map((l) => ({ ...l, side: l.side === 'debit' ? 'credit' : 'debit' })),
  });
}

/** Credit-minus-debit balance per account: for party accounts, what QAPDA owes them. */
export function balances(entries: JournalEntry[]): Map<string, Paise> {
  const m = new Map<string, Paise>();
  for (const e of entries) {
    for (const l of e.lines) {
      const k = accountKey(l.account);
      m.set(k, (m.get(k) ?? 0) + (l.side === 'credit' ? l.paise : -l.paise));
    }
  }
  return m;
}
