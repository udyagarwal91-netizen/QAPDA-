import { describe, it, expect } from 'vitest';
import { tierLimit, checkTierFee, type FeeTier } from './src';

describe('fee tiers (PRD 18.1, decision 0007)', () => {
  it('limit is always 2 × fee', () => {
    expect(tierLimit(10_000_00)).toBe(20_000_00);
    expect(tierLimit(1_00_000_00)).toBe(2_00_000_00);
  });
  it('fees from ₹10,000 to ₹10,00,000, whole rupees, no duplicates', () => {
    const existing: FeeTier[] = [{ id: 'a', fee_paise: 10_000_00, limit_paise: 20_000_00, retired_at: null }];
    expect(checkTierFee(2_00_000_00, existing)).toEqual({ ok: true });
    expect(checkTierFee(5_000_00, existing)).toMatchObject({ ok: false });
    expect(checkTierFee(20_00_000_00, existing)).toMatchObject({ ok: false });
    expect(checkTierFee(10_000_50, existing)).toMatchObject({ ok: false });
    expect(checkTierFee(10_000_00, existing)).toMatchObject({ ok: false, message: 'That tier already exists' });
  });
});
