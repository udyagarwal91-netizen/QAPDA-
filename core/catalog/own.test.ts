import { describe, it, expect } from 'vitest';
import { ownItemProblems, rupeesToPaise } from './src';

describe('rupeesToPaise', () => {
  it('reads what people type', () => {
    expect(rupeesToPaise('99')).toBe(9900);
    expect(rupeesToPaise('99.5')).toBe(9950);
    expect(rupeesToPaise('₹1,299.00')).toBe(129900);
    expect(rupeesToPaise('12.345')).toBeNull();
    expect(rupeesToPaise('abc')).toBeNull();
  });
});

describe('ownItemProblems (same rules as catalog.save_own_item)', () => {
  const ok = { name: 'Cotton socks', hsn: '6115', gst_bps: 500, price_paise: 9900 };
  it('accepts a good item', () => expect(ownItemProblems(ok)).toEqual([]));
  it('explains each mistake', () => {
    expect(ownItemProblems({ ...ok, hsn: '42' })).toContain('HSN code is 4 to 8 digits (on your purchase bill)');
    expect(ownItemProblems({ ...ok, gst_bps: 700 })).toContain('Choose GST: 0%, 5%, 12%, 18% or 28%');
    expect(ownItemProblems({ ...ok, price_paise: 59900, mrp_paise: 49900 })).toContain('Selling price cannot be more than the MRP');
    expect(ownItemProblems({ ...ok, code: 'bad code!' })).toContain('Barcode can have letters, digits and dashes (4–32)');
  });
});
