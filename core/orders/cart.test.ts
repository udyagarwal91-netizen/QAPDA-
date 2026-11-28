import { describe, it, expect } from 'vitest';
import { boxProblem, lockedContents, boxMrp, maxBoxes, firstOrderCheck, boxSummary, refillPay, refillCheck, upgradeCheck, type CartSku, type CartUnit } from './src';

// Same example as db/tests/checks_0014.sql (CLN-BXT, MRP ₹300).
const skus: CartSku[] = [['ws', 'White', 'S'], ['wm', 'White', 'M'], ['wl', 'White', 'L'], ['bs', 'Black', 'S'], ['bm', 'Black', 'M']]
  .map(([id, colour, size]) => ({ id: id!, code: `CLN-BXT-${id}`, colour: colour!, size: size!, mrp_paise: 30000, stock: 200 }));
const U = (colour_rule: CartUnit['colour_rule'], size_rule: CartUnit['size_rule'], rule_detail: CartUnit['rule_detail'], pieces_per_box: number): CartUnit =>
  ({ id: 'u', code: 'U', name: null, product_id: 'p', product_name: 'P', brand_id: 'b', brand_name: 'B', has_colours: true, colour_rule, size_rule, rule_detail, pieces_per_box });
const SP = U('buyer_picks_one', 'brand_locks_ratio', { ratio: { S: 1, M: 2, L: 1 } }, 4);
const SO = U('buyer_picks_one', 'buyer_splits_total', { per_colour: 6 }, 6);
const BP = U('buyer_picks_several', 'brand_locks_ratio', { min_colours: 2, ratio: { S: 1, M: 1 } }, 4);
const AL = U('brand_locks_set', 'any_size_moq', { locked_colours: ['White'], moq: 12 }, 12);
const it_ = (id: string, qty: number) => ({ sku_id: id, qty });

describe('box contents (PRD 15.3) — same words as catalog.box_problem', () => {
  it('solid pack: one colour, brand ratio', () => {
    expect(boxProblem(SP, skus, [it_('ws', 1), it_('wm', 2), it_('wl', 1)])).toBeNull();
    expect(boxProblem(SP, skus, [it_('ws', 1), it_('wm', 1), it_('wl', 1)])).toMatch(/^Sizes must follow/);
    expect(boxProblem(SP, skus, [it_('ws', 1), it_('bm', 2), it_('wl', 1)])).toBe('Choose exactly one colour for this box');
  });
  it('buyer splits, buyer picks several, assorted loose', () => {
    expect(boxProblem(SO, skus, [it_('ws', 4), it_('wl', 2)])).toBeNull();
    expect(boxProblem(SO, skus, [it_('ws', 5)])).toMatch(/^Allocate exactly 6/);
    expect(boxProblem(BP, skus, [it_('ws', 1), it_('wm', 1)])).toBe('Choose at least 2 colours');
    expect(boxProblem(BP, skus, [it_('ws', 1), it_('wm', 1), it_('bs', 1), it_('bm', 1)])).toBeNull();
    expect(boxProblem(AL, skus, [it_('ws', 6), it_('wm', 6)])).toBeNull();
    expect(boxProblem(AL, skus, [it_('bs', 12)])).toMatch(/^This box holds only/);
  });
  it('builds the only possible contents of a locked box', () => {
    expect(lockedContents(SP, skus, 'White')).toEqual([it_('ws', 1), it_('wm', 2), it_('wl', 1)]);
    expect(lockedContents(SP, skus)).toBeNull();
    expect(lockedContents(SO, skus, 'White')).toBeNull();
  });
});

describe('cart (decision 0010)', () => {
  it('box value and the most boxes stock allows', () => {
    const box = [it_('ws', 1), it_('wm', 2), it_('wl', 1)];
    expect(boxMrp(skus, box)).toBe(120000);
    expect(maxBoxes(skus, box)).toBe(100);           // White M: 200 / 2
    expect(maxBoxes(skus, box, { wm: 180 })).toBe(10); // 20 left / 2
  });
  it('first order must be 95%–105% of the limit', () => {
    expect(firstOrderCheck(1800000, 2000000)).toMatchObject({ ok: false, message: 'Add goods worth ₹1,000 more at MRP (first order: at least 95% of your limit)' });
    expect(firstOrderCheck(2160000, 2000000)).toMatchObject({ ok: false, message: 'Remove goods worth ₹600 at MRP (first order: at most 105% of your limit)' });
    expect(firstOrderCheck(2040000, 2000000)).toMatchObject({ ok: true, min: 1900000, max: 2100000 });
    expect(firstOrderCheck(1900000, 2000000).ok).toBe(true);
    expect(firstOrderCheck(2100000, 2000000).ok).toBe(true);
  });
});

describe('boxSummary (receive by box)', () => {
  const sku = (id: string, colour: string | null, size: string) => ({ id, code: id, product: 'Polo Tee', colour, size, mrp_paise: 49900 });
  it('groups the box pieces by SKU in a readable line', () => {
    const out = boxSummary([
      { serial: 'A', sku: sku('m', 'White', 'M') }, { serial: 'B', sku: sku('l', 'White', 'L') }, { serial: 'C', sku: sku('m', 'White', 'M') },
    ]);
    expect(out).toEqual([
      { sku_id: 'm', label: 'Polo Tee · White · M', serials: ['A', 'C'] },
      { sku_id: 'l', label: 'Polo Tee · White · L', serials: ['B'] },
    ]);
  });
  it('leaves out a missing colour', () => {
    expect(boxSummary([{ serial: 'A', sku: sku('x', null, 'Free') }])[0]!.label).toBe('Polo Tee · Free');
  });
});

describe('refill', () => {
  it('pay = refill price × pieces; unknown SKU → null', () => {
    const lines = [{ boxes: 2, contents: [{ sku_id: 'm', qty: 2 }, { sku_id: 's', qty: 1 }] }];
    expect(refillPay(lines, { m: { refill_price_paise: 18000 }, s: { refill_price_paise: 18000 } })).toBe(108000);
    expect(refillPay(lines, { m: { refill_price_paise: 18000 } })).toBeNull();
  });
  it('must fit in the free limit', () => {
    expect(refillCheck(240000, 300000).ok).toBe(true);
    expect(refillCheck(240000, 200000).message).toBe('Remove goods worth ₹400 at MRP — you have ₹2,000 free in your limit');
    expect(refillCheck(0, 1).ok).toBe(false);
  });
});

describe('upgradeCheck (PRD 18.3)', () => {
  it('95%–105% of 2 × top-up, within the free limit', () => {
    expect(upgradeCheck(2040000, 2000000, 3590000).ok).toBe(true);
    expect(upgradeCheck(1200000, 2000000, 3590000).message).toBe('Add goods worth ₹7,000 more at MRP (upgrade order: 95%–105% of ₹20,000)');
    expect(upgradeCheck(2160000, 2000000, 3590000).ok).toBe(false);
    expect(upgradeCheck(2040000, 2000000, 1000000).message).toBe('Only ₹10,000 free in your limit');
  });
});
