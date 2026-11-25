import { describe, it, expect } from 'vitest';
import { resolveRefillMargin, percentToBps, formatBps, checkRefillMargin, checkMrpDecision, brandShareBps, type RateRule } from './src';

const at = '2026-11-25T10:00:00Z';
const rule = (scope: RateRule['scope'], scope_ref: string, bps: number | null, seq: number, starts_at = '2026-11-01T00:00:00Z'): RateRule => ({ scope, scope_ref, bps, starts_at, seq });

describe('refill margin priority (PRD 17.2, decision 0007)', () => {
  const rules = [rule('global', '', 4000, 1), rule('brand', 'colin', 3500, 2), rule('category', 'accessories', 3000, 3), rule('tier', 't1l', 4200, 4), rule('retailer', 'r1042', 3500, 5)];
  it('picks the most specific: retailer > tier > category > brand > global', () => {
    expect(resolveRefillMargin(rules, { retailer: 'r1042', tier: 't1l', category: 'Accessories', brand: 'colin' }, at)).toEqual({ bps: 3500, level: 'retailer' });
    expect(resolveRefillMargin(rules, { retailer: 'r9', tier: 't1l', category: 'Accessories', brand: 'colin' }, at)).toEqual({ bps: 4200, level: 'tier' });
    expect(resolveRefillMargin(rules, { retailer: 'r9', tier: 't10k', category: ' ACCESSORIES ', brand: 'colin' }, at)).toEqual({ bps: 3000, level: 'category' });
    expect(resolveRefillMargin(rules, { category: 'Trunks', brand: 'colin' }, at)).toEqual({ bps: 3500, level: 'brand' });
    expect(resolveRefillMargin(rules, {}, at)).toEqual({ bps: 4000, level: 'global' });
  });
  it('a removed override falls back; a future change is not yet in force; same-instant changes go by entry order', () => {
    const more = [...rules, rule('retailer', 'r1042', null, 6), rule('global', '', 2500, 7, '2026-12-01T00:00:00Z'), rule('brand', 'colin', 3300, 8)];
    expect(resolveRefillMargin(more, { retailer: 'r1042' }, at)).toEqual({ bps: 4000, level: 'global' });
    expect(resolveRefillMargin(more, {}, '2026-12-02T00:00:00Z')).toEqual({ bps: 2500, level: 'global' });
    expect(resolveRefillMargin(more, { brand: 'colin' }, at)).toEqual({ bps: 3300, level: 'brand' });
  });
});

describe('percent entry without floats', () => {
  it('parses and formats', () => {
    expect(percentToBps('40')).toBe(4000);
    expect(percentToBps('37.5%')).toBe(3750);
    expect(percentToBps('12.25')).toBe(1225);
    expect(percentToBps('abc')).toBeNull();
    expect(percentToBps('12.345')).toBeNull();
    expect(formatBps(4000)).toBe('40%');
    expect(formatBps(3750)).toBe('37.5%');
    expect(formatBps(1225)).toBe('12.25%');
  });
  it('margins: 20% minimum, up to 100%, warning above 50% (decision 0007)', () => {
    expect(checkRefillMargin(1999)).toMatchObject({ ok: false });
    expect(checkRefillMargin(4000)).toEqual({ ok: true });
    expect(checkRefillMargin(5000)).toEqual({ ok: true });
    expect(checkRefillMargin(6000)).toMatchObject({ ok: true, warning: expect.stringContaining('QAPDA pays the difference') });
    expect(checkRefillMargin(10001)).toMatchObject({ ok: false });
  });
});

describe('MRP decisions (PRD 14.1, 17.1)', () => {
  it('keep the brand rate at most half the MRP', () => {
    expect(checkMrpDecision(44900, 20000)).toEqual({ ok: true });
    expect(checkMrpDecision(39900, 20000)).toMatchObject({ ok: false, message: expect.stringContaining('at most half') });
    expect(brandShareBps(49900, 20000)).toBe(4008);
  });
});
