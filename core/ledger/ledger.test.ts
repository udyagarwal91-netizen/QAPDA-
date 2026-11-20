import { describe, it, expect } from 'vitest';
import {
  rupees, pctOf, formatINR, priceBreakdown, validateBrandRate, splitBrandSale,
  franchiseeFeePaid, pieceDay30Close, customerPayment, onlineSaleBrand, posDigitalSaleBrand,
  posCashSaleBrand, stockAuditMissing, onlineSaleOwn, deliveryFee, reverseFreight, referralShare,
  feeRefund, walletRecharge, walletUsage, balances, reverse, assertBalanced, entry,
  planWeeklySettlement, recoverOverdueDue, JournalEntry,
} from './src';

const T = '2026-11-20T10:00:00Z';
let n = 0;
const base = () => ({ occurredAt: T, idempotencyKey: `k${++n}` });
const terms = { mrp: rupees(200), brandRate: rupees(100) }; // PRD worked example: brand at the 50% cap

describe('money', () => {
  it('works in whole paise', () => {
    expect(rupees(200)).toBe(20000);
    expect(pctOf(20000, 1000)).toBe(2000);
    expect(pctOf(333, 5000)).toBe(167); // half-up
    expect(formatINR(7600)).toBe('₹76');
    expect(() => rupees(0.001)).not.toThrow();
  });
});

describe('price structure (PRD 17)', () => {
  it('matches the PRD table: ₹100 brand, ₹20 QAPDA, ₹120 refill, ₹80 retailer', () => {
    expect(priceBreakdown(terms)).toEqual({
      mrp: 20000, brandRate: 10000, qapdaMargin: 2000, refillRate: 12000, retailerMarginAtMrp: 8000,
    });
  });
  it('blocks a brand rate above 50% of MRP', () => {
    expect(validateBrandRate(20000, 10001)).toBe('Brand rate cannot exceed 50% of MRP');
    expect(validateBrandRate(20000, 10000)).toBeNull();
  });
  it('a brand below the cap leaves more for the retailer', () => {
    expect(priceBreakdown({ mrp: 20000, brandRate: 8000 }).retailerMarginAtMrp).toBe(10000);
  });
  it('never takes a discount from the brand rate', () => {
    const s = splitBrandSale(terms, { fromQapda: 1000, fromRetailer: 2000 });
    expect(s.brandRate).toBe(10000);
    expect(s.sellingPrice).toBe(17000);
    expect(s.qapdaMargin).toBe(1000);
    expect(s.retailerMargin).toBe(6000);
  });
  it('refuses a QAPDA campaign that takes the retailer below 20% of MRP', () => {
    expect(() => splitBrandSale(terms, { fromQapda: 0, fromRetailer: 4001 })).toThrow(/below 20%/);
    expect(splitBrandSale(terms, { fromQapda: 0, fromRetailer: 4000 }).retailerMargin).toBe(4000);
  });
  it('lets the retailer go below 20% by his own choice', () => {
    const s = splitBrandSale(terms, { fromQapda: 0, fromRetailer: 4000, retailerVoluntary: 1500 });
    expect(s.retailerMargin).toBe(2500);
    expect(s.sellingPrice).toBe(14500);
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
    const e = posCashSaleBrand({ ...base(), franchiseeId: 'F1', terms });
    const r = reverse(e, T, 'rev1', 'scanned by mistake');
    for (const v of balances([e, r]).values()) expect(v).toBe(0);
  });
});

describe('PRD 20.3 worked example — one ₹200 piece sold online', () => {
  it('retailer receives ₹76, brand ₹100, QAPDA ₹20, gateway ₹4', () => {
    const gatewayFee = pctOf(20000, 200); // 2%
    const entries: JournalEntry[] = [
      customerPayment({ ...base(), gross: 20000, gatewayFee }),
      onlineSaleBrand({ ...base(), franchiseeId: 'F1', terms, gatewayFee }),
      pieceDay30Close({ ...base(), brandId: 'B1', franchiseeId: 'F1', brandRate: 10000 }),
    ];
    const b = balances(entries);
    expect(b.get('franchisee_payable:F1')).toBe(7600);
    expect(b.get('brand_payable:B1')).toBe(10000);
    expect(b.get('qapda_b2b_margin:qapda')).toBe(2000);
    expect(b.get('collections_pending:qapda')).toBe(0);
    expect(b.get('stock_clearing:F1')).toBe(0); // brand cost recovered from the sale
    expect(b.get('gateway_fees:qapda')).toBe(0); // gateway cost passed to the retailer
    expect(-(b.get('escrow_cash:qapda') ?? 0)).toBe(19600); // cash in escrow = what is owed out + QAPDA's margin
  });
  it('the customer-paid delivery fee goes to the retailer when his own boy delivers', () => {
    const b = balances([
      customerPayment({ ...base(), gross: 3000, gatewayFee: 0 }),
      deliveryFee({ ...base(), by: 'own_boy', franchiseeId: 'F1', fee: 3000 }),
    ]);
    expect(b.get('franchisee_payable:F1')).toBe(3000);
  });
  it('the delivery fee pays the rider when the QAPDA fleet delivers', () => {
    const b = balances([
      customerPayment({ ...base(), gross: 3000, gatewayFee: 0 }),
      deliveryFee({ ...base(), by: 'qapda_fleet', riderId: 'R1', fee: 3000, riderEarning: 2500 }),
    ]);
    expect(b.get('rider_payable:R1')).toBe(2500);
    expect(b.get('qapda_delivery:qapda')).toBe(500);
  });
});

describe('edge cases', () => {
  it('a retailer whose own discount leaves less than the gateway fee is debited, not refused', () => {
    const e = onlineSaleBrand({
      ...base(), franchiseeId: 'F1', terms, gatewayFee: 400,
      discount: { fromQapda: 0, fromRetailer: 0, retailerVoluntary: 7800 }, // margin left ₹2, gateway ₹4
    });
    const b = balances([e]);
    expect(b.get('franchisee_payable:F1')).toBe(-200);
    expect(b.get('stock_clearing:F1')).toBe(10000); // brand rate still fully covered
  });
});

describe('shop (POS) sales', () => {
  it('cash sale: retailer owes ₹120 (brand rate + QAPDA margin)', () => {
    const b = balances([posCashSaleBrand({ ...base(), franchiseeId: 'F1', terms })]);
    expect(b.get('franchisee_payable:F1')).toBe(-12000);
  });
  it('UPI sale through the QAPDA QR: retailer is owed his margin less the gateway fee', () => {
    const b = balances([posDigitalSaleBrand({ ...base(), franchiseeId: 'F1', terms, gatewayFee: 400 })]);
    expect(b.get('franchisee_payable:F1')).toBe(7600);
  });
  it('a missing piece at stock audit is charged like a cash sale', () => {
    const e = stockAuditMissing({ ...base(), franchiseeId: 'F1', terms });
    expect(e.kind).toBe('stock_audit_missing');
    expect(balances([e]).get('franchisee_payable:F1')).toBe(-12000);
  });
});

describe('other events', () => {
  it("own product online: retailer gets price less service charge and gateway", () => {
    const b = balances([
      customerPayment({ ...base(), gross: 50000, gatewayFee: 1000 }),
      onlineSaleOwn({ ...base(), franchiseeId: 'F1', price: 50000, serviceCharge: 2500, gatewayFee: 1000 }),
    ]);
    expect(b.get('franchisee_payable:F1')).toBe(46500);
    expect(b.get('qapda_service_charge:qapda')).toBe(2500);
  });
  it('reverse freight is charged to the franchisee', () => {
    expect(balances([reverseFreight({ ...base(), franchiseeId: 'F1', amount: 8000 })]).get('franchisee_payable:F1')).toBe(-8000);
  });
  it('territory referral: 3% of ₹200 moves from fulfilling to home franchisee', () => {
    const b = balances([referralShare({ ...base(), fulfillingId: 'F2', homeId: 'F1', sellingPrice: 20000, shareBps: 300 })]);
    expect(b.get('franchisee_payable:F1')).toBe(600);
    expect(b.get('franchisee_payable:F2')).toBe(-600);
  });
  it('refund: returning ₹20,000 MRP returns the full ₹10,000 fee; ₹5,000 returns ₹2,500', () => {
    expect(balances([feeRefund({ ...base(), franchiseeId: 'F1', returnedMrp: rupees(20000), feeHeld: rupees(10000) })]).get('franchisee_payable:F1')).toBe(rupees(10000));
    expect(balances([feeRefund({ ...base(), franchiseeId: 'F1', returnedMrp: rupees(5000), feeHeld: rupees(10000) })]).get('franchisee_payable:F1')).toBe(rupees(2500));
  });
  it('wallet: recharge then AI usage', () => {
    const b = balances([
      walletRecharge({ ...base(), orgId: 'B1', amount: rupees(1000) }),
      walletUsage({ ...base(), orgId: 'B1', amount: rupees(40), product: 'ai' }),
    ]);
    expect(b.get('wallet:B1')).toBe(rupees(960));
    expect(b.get('qapda_ai_credits:qapda')).toBe(rupees(40));
  });
});

describe('weekly settlement', () => {
  const week: JournalEntry[] = [
    franchiseeFeePaid({ ...base(), franchiseeId: 'F1', amount: rupees(10000) }),
    // F1: one online sale (+₹76) and three cash sales (−₹360) → owes ₹284
    customerPayment({ ...base(), gross: 20000, gatewayFee: 400 }),
    onlineSaleBrand({ ...base(), franchiseeId: 'F1', terms, gatewayFee: 400 }),
    posCashSaleBrand({ ...base(), franchiseeId: 'F1', terms }),
    posCashSaleBrand({ ...base(), franchiseeId: 'F1', terms }),
    posCashSaleBrand({ ...base(), franchiseeId: 'F1', terms }),
    // F2: two UPI sales → owed ₹152
    posDigitalSaleBrand({ ...base(), franchiseeId: 'F2', terms, gatewayFee: 400 }),
    posDigitalSaleBrand({ ...base(), franchiseeId: 'F2', terms, gatewayFee: 400 }),
    // Brand B1: 100 pieces passed day 30 → owed ₹10,000
    ...Array.from({ length: 100 }, () => pieceDay30Close({ ...base(), brandId: 'B1', franchiseeId: 'F1', brandRate: 10000 })),
    { ...pieceDay30Close({ ...base(), brandId: 'B2', franchiseeId: 'F1', brandRate: 10000 }), occurredAt: '2026-11-30T00:00:00Z' },
  ];
  const plan = planWeeklySettlement(week, { runId: 'W47', cutoff: '2026-11-23T00:00:00Z', approvalThreshold: rupees(5000) });

  it('pays positive balances, with second approval above the threshold', () => {
    expect(plan.payouts).toEqual([
      { party: 'brand', orgId: 'B1', amount: rupees(10000), needsSecondApproval: true },
      { party: 'franchisee', orgId: 'F2', amount: 15200, needsSecondApproval: false },
    ]);
  });
  it('raises a due for a negative franchisee, payable in 3 days', () => {
    expect(plan.dues).toEqual([{ franchiseeId: 'F1', amount: 28400, dueBy: '2026-11-26T00:00:00.000Z' }]);
  });
  it('leaves entries after the cutoff for next week', () => {
    expect(plan.payouts.find((p) => p.orgId === 'B2')).toBeUndefined();
  });
  it('payout entries zero the paid accounts', () => {
    const b = balances([...week.filter((e) => e.occurredAt <= plan.cutoff), ...plan.payoutEntries]);
    expect(b.get('brand_payable:B1')).toBe(0);
    expect(b.get('franchisee_payable:F2')).toBe(0);
  });
  it('an unpaid due is recovered from the fee after 3 days and Refill is blocked', () => {
    const due = plan.dues[0]!;
    expect(recoverOverdueDue(due, rupees(10000), '2026-11-25T00:00:00Z', 'W47').entry).toBeNull();
    const r = recoverOverdueDue(due, rupees(10000), '2026-11-27T00:00:00Z', 'W47');
    expect(r.uncovered).toBe(0);
    expect(r.refillBlocked).toBe(true);
    const b = balances([...week, r.entry!]);
    expect(b.get('franchisee_payable:F1')).toBe(0);
    expect(b.get('franchisee_fee_held:F1')).toBe(rupees(10000) - 28400);
  });
});
