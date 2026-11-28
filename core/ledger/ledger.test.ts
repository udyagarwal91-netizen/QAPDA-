import { describe, it, expect } from 'vitest';
import {
  rupees, pctOf, formatINR, validateBrandRate, goodsLimit, refillPrice, splitOnlineSale,
  franchiseeFeePaid, pieceDay30Close, refillPaid, refillCancelled, customerPayment, onlineSale, posDigitalPayment,
  deliveryFee, reverseFreight, feeRefund, refillReturned, walletRecharge, walletUsage, gatewayFee,
  balances, reverse, assertBalanced, entry, planWeeklySettlement, recoverOverdueDue, JournalEntry,
} from './src';

const T = '2026-11-20T10:00:00Z';
let n = 0;
const base = () => ({ occurredAt: T, idempotencyKey: `k${++n}` });
// A ₹200 MRP piece with the brand at the 50% cap.
const PIECE = { mrp: rupees(200), brandRate: rupees(100) };

describe('money', () => {
  it('works in whole paise', () => {
    expect(rupees(200)).toBe(20000);
    expect(pctOf(20000, 1000)).toBe(2000);
    expect(pctOf(333, 5000)).toBe(167); // half-up
    expect(formatINR(480000)).toBe('₹4,800');
  });
});

describe("Param's franchisee model — the four steps", () => {
  it('Step 1: a ₹10,000 fee unlocks ₹20,000 of goods at MRP; tiers double the same way', () => {
    expect(goodsLimit(rupees(10000))).toBe(rupees(20000));
    expect(goodsLimit(rupees(20000))).toBe(rupees(40000));
    expect(goodsLimit(rupees(50000))).toBe(rupees(100000));
    expect(goodsLimit(rupees(100000))).toBe(rupees(200000));
  });

  it('Step 1: QAPDA is covered — brands are paid at most ₹10,000 for the ₹20,000 first stock, out of the ₹10,000 fee', () => {
    const entries: JournalEntry[] = [franchiseeFeePaid({ ...base(), franchiseeId: 'F1', amount: rupees(10000) })];
    // 100 pieces of ₹200 MRP = ₹20,000; each passes day 30, brand owed ₹100 each
    for (let i = 0; i < 100; i++) entries.push(pieceDay30Close({ ...base(), brandId: 'B1', franchiseeId: 'F1', brandRate: PIECE.brandRate }));
    const plan = planWeeklySettlement(entries, { runId: 'W1', cutoff: '2026-12-31T00:00:00Z', approvalThreshold: rupees(50000) });
    const b = balances([...entries, ...plan.payoutEntries]);
    expect(b.get('brand_payable:B1')).toBe(0); // brand paid ₹10,000
    expect(b.get('escrow_cash:qapda') ?? 0).toBe(0); // fee in, brand out: QAPDA never out of pocket
    expect(b.get('franchisee_fee_held:F1')).toBe(rupees(10000)); // fee still held for a refund
  });

  it('Step 2: refilling ₹8,000 MRP at a 40% margin costs ₹4,800; QAPDA keeps ₹800 above the ₹4,000 brand cost', () => {
    const r = refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 40 }], marginBps: 4000, paidFrom: 'payment' });
    expect(r.totals).toEqual({ mrp: rupees(8000), pay: rupees(4800), brand: rupees(4000), qapda: rupees(800) });
  });

  it('Step 2: the margin is configurable — at 30% the same refill costs ₹5,600 and QAPDA keeps ₹1,600', () => {
    const r = refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 40 }], marginBps: 3000, paidFrom: 'payment' });
    expect(r.totals.pay).toBe(rupees(5600));
    expect(r.totals.qapda).toBe(rupees(1600));
  });

  it('Step 2: refill can be paid from his online-sales balance with QAPDA', () => {
    const b = balances([
      customerPayment({ ...base(), gross: rupees(200), gatewayFee: 400 }),
      onlineSale({ ...base(), franchiseeId: 'F1', goods: 'brand', sellingPrice: rupees(200), cutBps: 1500, gatewayFee: 400 }),
      refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 1 }], paidFrom: 'balance' }),
    ]);
    expect(b.get('franchisee_payable:F1')).toBe(rupees(170) - rupees(120)); // ₹50 left to pay out (QAPDA pays the gateway fee)
  });

  it('Step 2: the margin is never below 20%; above the brand-rate floor QAPDA funds the gap (decision 0007)', () => {
    expect(() => refillPrice(PIECE.mrp, PIECE.brandRate, 1500)).toThrow(/below 20%/);
    const r = refillPrice(PIECE.mrp, PIECE.brandRate, 5500); // ₹200 MRP, 55% → refill ₹90 < brand ₹100
    expect(r.refillPrice).toBe(rupees(90));
    expect(r.qapdaShare).toBe(-rupees(10));
    const b = balances([refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 1 }], marginBps: 5500, paidFrom: 'payment' })]);
    expect(b.get('stock_clearing:F1')).toBe(rupees(100)); // the brand still gets its full rate
    expect(b.get('qapda_b2b_margin:qapda')).toBe(-rupees(10)); // QAPDA pays the difference
  });

  it('a cancelled refill goes back to the shop\'s balance and undoes the brand cost and QAPDA share', () => {
    const b = balances([
      refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 2 }], paidFrom: 'payment' }),
      refillCancelled({ ...base(), franchiseeId: 'F1', pay: rupees(240), brand: rupees(200) }),
    ]);
    expect(b.get('stock_clearing:F1')).toBe(0);
    expect(b.get('qapda_b2b_margin:qapda')).toBe(0);
    expect(b.get('franchisee_payable:F1')).toBe(rupees(240));
  });

  it('Step 4: returning all ₹20,000 of goods returns the full ₹10,000 fee; ₹5,000 returns ₹2,500', () => {
    expect(balances([feeRefund({ ...base(), franchiseeId: 'F1', returnedMrp: rupees(20000), feeHeld: rupees(10000) })]).get('franchisee_payable:F1')).toBe(rupees(10000));
    expect(balances([feeRefund({ ...base(), franchiseeId: 'F1', returnedMrp: rupees(5000), feeHeld: rupees(10000) })]).get('franchisee_payable:F1')).toBe(rupees(2500));
  });

  it('a first-stock piece passing day 30 is paid to the brand out of the fee', () => {
    const b = balances([
      franchiseeFeePaid({ ...base(), franchiseeId: 'F1', amount: rupees(10000) }),
      pieceDay30Close({ ...base(), brandId: 'B1', franchiseeId: 'F1', brandRate: PIECE.brandRate, paidFrom: 'fee' }),
    ]);
    expect(b.get('franchisee_fee_held:F1')).toBe(rupees(9900));
    expect(b.get('brand_payable:B1')).toBe(rupees(100));
  });

  it('a refilled piece nets the brand cost to zero once it passes day 30', () => {
    const b = balances([
      refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 1 }], paidFrom: 'payment' }),
      pieceDay30Close({ ...base(), brandId: 'B1', franchiseeId: 'F1', brandRate: PIECE.brandRate }),
    ]);
    expect(b.get('stock_clearing:F1')).toBe(0);
    expect(b.get('brand_payable:B1')).toBe(rupees(100));
    expect(b.get('qapda_b2b_margin:qapda')).toBe(rupees(20));
  });
});

describe('brand rate cap', () => {
  it('blocks a brand rate above 50% of MRP', () => {
    expect(validateBrandRate(20000, 10001)).toBe('Brand rate cannot exceed 50% of MRP');
    expect(validateBrandRate(20000, 10000)).toBeNull();
  });
});

describe('online sales — QAPDA holds a configurable cut', () => {
  it('₹200 sale with a 15% agreed cut: QAPDA ₹30 (pays the ₹4 gateway fee from it), retailer ₹170', () => {
    expect(splitOnlineSale(rupees(200), 1500, 400)).toEqual({ sellingPrice: 20000, qapdaCut: 3000, gatewayFee: 400, toRetailer: 17000 });
  });
  it('an aggressive offer at ₹150 with a 10% cut still pays the retailer the balance', () => {
    const b = balances([
      customerPayment({ ...base(), gross: rupees(150), gatewayFee: 300 }),
      onlineSale({ ...base(), franchiseeId: 'F1', goods: 'brand', sellingPrice: rupees(150), cutBps: 1000, gatewayFee: 300 }),
    ]);
    expect(b.get('franchisee_payable:F1')).toBe(rupees(150) - rupees(15));
    expect(b.get('qapda_online_cut:qapda')).toBe(rupees(15));
    expect(b.get('collections_pending:qapda')).toBe(0);
  });
  it("the retailer's own goods carry a service charge instead of a cut", () => {
    const b = balances([
      customerPayment({ ...base(), gross: rupees(500), gatewayFee: 1000 }),
      onlineSale({ ...base(), franchiseeId: 'F1', goods: 'own', sellingPrice: rupees(500), cutBps: 500, gatewayFee: 1000 }),
    ]);
    expect(b.get('franchisee_payable:F1')).toBe(rupees(475));
    expect(b.get('qapda_service_charge:qapda')).toBe(rupees(25));
  });
  it('shop sales on the QAPDA UPI QR pass to the retailer in full; QAPDA pays the gateway fee', () => {
    expect(balances([posDigitalPayment({ ...base(), franchiseeId: 'F1', amount: rupees(200), gatewayFee: 400 })]).get('franchisee_payable:F1')).toBe(20000);
  });
});

describe('postings always balance', () => {
  it('refuses an unbalanced entry', () => {
    expect(() =>
      assertBalanced({ ...base(), kind: 'payout', lines: [
        { account: { kind: 'escrow_cash' }, side: 'debit', paise: 100 },
        { account: { kind: 'brand_payable', orgId: 'B1' }, side: 'credit', paise: 99 },
      ] }),
    ).toThrow(/≠/);
  });
  it('refuses fractional paise', () => {
    expect(() => entry({ ...base(), kind: 'payout' }, [[{ kind: 'escrow_cash' }, 'debit', 1.5], [{ kind: 'qapda_ads' }, 'credit', 1.5]])).toThrow();
  });
  it('a reversal cancels the original exactly', () => {
    const e = refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 3 }], paidFrom: 'payment' });
    const r = reverse(e, T, 'rev1', 'refill cancelled');
    for (const v of balances([e, r]).values()) expect(v).toBe(0);
  });
  it('a QAPDA-subsidised delivery debits QAPDA instead of failing', () => {
    const b = balances([
      customerPayment({ ...base(), gross: 2000, gatewayFee: 0 }),
      deliveryFee({ ...base(), by: 'qapda_fleet', riderId: 'R1', fee: 2000, riderEarning: 2500 }),
    ]);
    expect(b.get('rider_payable:R1')).toBe(2500);
    expect(b.get('qapda_delivery:qapda')).toBe(-500);
  });
});

describe('other events', () => {
  it('delivery fee: to the retailer if his own boy delivers, to rider + QAPDA if the fleet does', () => {
    expect(balances([deliveryFee({ ...base(), by: 'own_boy', franchiseeId: 'F1', fee: 3000 })]).get('franchisee_payable:F1')).toBe(3000);
    const b = balances([deliveryFee({ ...base(), by: 'qapda_fleet', riderId: 'R1', fee: 3000, riderEarning: 2500 })]);
    expect(b.get('rider_payable:R1')).toBe(2500);
    expect(b.get('qapda_delivery:qapda')).toBe(500);
  });
  it('reverse freight is charged to the franchisee', () => {
    expect(balances([reverseFreight({ ...base(), franchiseeId: 'F1', amount: 8000 })]).get('franchisee_payable:F1')).toBe(-8000);
  });
  it('exit refund comes only from the free fee (decision 0028)', () => {
    const b = balances([feeRefund({ ...base(), franchiseeId: 'F1', returnedMrp: rupees(2000), feeHeld: rupees(1500), feeReserved: rupees(800) })]);
    expect(b.get('franchisee_payable:F1')).toBe(rupees(700));
  });
  it('a refilled piece returned on exit gives back the refill price and reverses the refill', () => {
    const b = balances([
      refillPaid({ ...base(), franchiseeId: 'F1', lines: [{ ...PIECE, qty: 1 }], paidFrom: 'balance' }),
      refillReturned({ ...base(), franchiseeId: 'F1', refillPrice: rupees(120), brandRate: PIECE.brandRate }),
    ]);
    expect(b.get('franchisee_payable:F1')).toBe(0);
    expect(b.get('stock_clearing:F1') ?? 0).toBe(0);
    expect(b.get('qapda_b2b_margin:qapda') ?? 0).toBe(0);
  });
  it('wallet: recharge then AI usage', () => {
    const b = balances([
      walletRecharge({ ...base(), orgId: 'B1', amount: rupees(1000) }),
      walletUsage({ ...base(), orgId: 'B1', amount: rupees(40), product: 'ai' }),
    ]);
    expect(b.get('wallet:B1')).toBe(rupees(960));
    expect(b.get('qapda_ai_credits:qapda')).toBe(rupees(40));
  });
  it('wallet recharge with the gateway fee: escrow holds what actually arrived', () => {
    const b = balances([
      walletRecharge({ ...base(), orgId: 'B1', amount: rupees(1000) }),
      gatewayFee({ ...base(), amount: rupees(20) }),
    ]);
    expect(b.get('wallet:B1')).toBe(rupees(1000));
    expect(b.get('escrow_cash:qapda')).toBe(-rupees(980));
  });
});

describe('weekly settlement', () => {
  const week: JournalEntry[] = [
    franchiseeFeePaid({ ...base(), franchiseeId: 'F1', amount: rupees(10000) }),
    // F2 sold two pieces online at ₹200 with a 15% cut → owed ₹340 (QAPDA pays the gateway fee)
    customerPayment({ ...base(), gross: 40000, gatewayFee: 800 }),
    onlineSale({ ...base(), franchiseeId: 'F2', goods: 'brand', sellingPrice: 20000, cutBps: 1500, gatewayFee: 400 }),
    onlineSale({ ...base(), franchiseeId: 'F2', goods: 'brand', sellingPrice: 20000, cutBps: 1500, gatewayFee: 400 }),
    // F1 owes ₹80 reverse freight
    reverseFreight({ ...base(), franchiseeId: 'F1', amount: 8000 }),
    // Brand B1: 100 pieces passed day 30 → owed ₹10,000
    ...Array.from({ length: 100 }, () => pieceDay30Close({ ...base(), brandId: 'B1', franchiseeId: 'F1', brandRate: 10000 })),
    { ...pieceDay30Close({ ...base(), brandId: 'B2', franchiseeId: 'F1', brandRate: 10000 }), occurredAt: '2026-11-30T00:00:00Z' },
  ];
  const plan = planWeeklySettlement(week, { runId: 'W47', cutoff: '2026-11-23T00:00:00Z', approvalThreshold: rupees(5000) });

  it('pays positive balances, with second approval above the threshold', () => {
    expect(plan.payouts).toEqual([
      { party: 'brand', orgId: 'B1', amount: rupees(10000), needsSecondApproval: true },
      { party: 'franchisee', orgId: 'F2', amount: 34000, needsSecondApproval: false },
    ]);
  });
  it('raises a due for a negative franchisee, payable in 3 days', () => {
    expect(plan.dues).toEqual([{ franchiseeId: 'F1', amount: 8000, dueBy: '2026-11-26T00:00:00.000Z' }]);
  });
  it('leaves entries after the cutoff for next week', () => {
    expect(plan.payouts.find((p) => p.orgId === 'B2')).toBeUndefined();
  });
  it('payout entries zero the paid accounts', () => {
    const b = balances([...week.filter((e) => e.occurredAt <= plan.cutoff), ...plan.payoutEntries]);
    expect(b.get('brand_payable:B1')).toBe(0);
    expect(b.get('franchisee_payable:F2')).toBe(0);
  });
  it('an unpaid due is recovered from the fee after 3 days and Refill waits until he is back in credit', () => {
    const due = plan.dues[0]!;
    expect(recoverOverdueDue(due, rupees(10000), '2026-11-25T00:00:00Z', 'W47').entry).toBeNull();
    const r = recoverOverdueDue(due, rupees(10000), '2026-11-27T00:00:00Z', 'W47');
    expect(r.uncovered).toBe(0);
    const b = balances([...week, r.entry!]);
    expect(b.get('franchisee_payable:F1')).toBe(0);
  });
});

import { canDispute, statementCsv } from './src/client';
describe('statements (decision 0039)', () => {
  it('can be disputed for 7 days', () => {
    const t = Date.parse('2026-11-28T00:00:00Z');
    expect(canDispute('2026-11-22T00:00:00Z', t)).toBe(true);
    expect(canDispute('2026-11-20T00:00:00Z', t)).toBe(false);
  });
  it('downloads as CSV', () => {
    const csv = statementCsv({ statement: 's', from: '', to: '', amount_paise: 50000, direction: 'payout',
      lines: [{ at: '2026-11-27T10:00:00Z', kind: 'online_sale', note: 'Online sale, "big"', order_id: 'o1', piece: null, paise: 50000 }] });
    expect(csv.split('\n')[1]).toBe('2026-11-27 10:00:00,online_sale,"Online sale, ""big""",o1,,500.00');
  });
  it('CSV shows the opening and closing balance so the lines add up to the statement (0061)', () => {
    const csv = statementCsv({ statement: 's', from: '', to: '', amount_paise: 200000, direction: 'payout',
      opening_paise: 300000, closing_paise: 500000, on_earlier_statements_paise: 300000,
      lines: [{ at: '2026-11-27T10:00:00Z', kind: 'online_sale', note: null, order_id: null, piece: null, paise: 200000 }] }).split('\n');
    expect(csv[1]).toBe(',,Opening balance,,,3000.00');
    expect(csv.slice(-3)).toEqual([',,Closing balance,,,5000.00', ',,On earlier statements,,,3000.00', ',,Statement payout,,,2000.00']);
  });
});
