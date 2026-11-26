import { describe, it, expect } from 'vitest';
import { financialYear, gstSplit, rupeesInWords } from './src';

// The same examples as db/tests/checks_0017.sql (pos.gst_split, pos.fy).
describe('gstSplit', () => {
  it('₹300 at 5%', () => expect(gstSplit(30000, 500)).toEqual({ taxable: 28571, cgst: 715, sgst: 714 }));
  it('₹999 at 12%', () => expect(gstSplit(99900, 1200)).toEqual({ taxable: 89196, cgst: 5352, sgst: 5352 }));
  it('always adds back to the price', () => {
    for (const p of [1, 99, 49900, 123457, 2500000]) for (const g of [0, 500, 1200, 1800]) {
      const s = gstSplit(p, g);
      expect(s.taxable + s.cgst + s.sgst).toBe(p);
      expect(s.cgst - s.sgst === 0 || s.cgst - s.sgst === 1).toBe(true);
    }
  });
  it('refuses bad input', () => {
    expect(() => gstSplit(10.5, 500)).toThrow();
    expect(() => gstSplit(100, 3000)).toThrow();
  });
});

describe('financialYear', () => {
  it('April to March in India time', () => {
    expect(financialYear(new Date('2026-11-26T10:00:00+05:30'))).toBe('2627');
    expect(financialYear(new Date('2027-03-31T23:30:00+05:30'))).toBe('2627');
    expect(financialYear(new Date('2027-04-01T00:30:00+05:30'))).toBe('2728');
  });
});

describe('rupeesInWords', () => {
  it('Indian numbering', () => {
    expect(rupeesInWords(129900)).toBe('Rupees One Thousand Two Hundred Ninety-Nine Only');
    expect(rupeesInWords(12345678950)).toBe('Rupees Twelve Crore Thirty-Four Lakh Fifty-Six Thousand Seven Hundred Eighty-Nine and Fifty Paise Only');
    expect(rupeesInWords(50)).toBe('Rupees Zero and Fifty Paise Only');
  });
});
