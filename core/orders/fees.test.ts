import { describe, it, expect } from 'vitest';
import { franchiseeFeePaid } from '../ledger/src/index';
import { feeDue, limitAfter, normaliseUtr, joinStep } from './src';

describe('franchisee fee (PRD 18.1, 18.3; decision 0009)', () => {
  it('joining pays the tier fee; upgrading pays only the difference; limit is 2 × fee', () => {
    expect(feeDue(10_000_00, 0)).toBe(10_000_00);
    expect(feeDue(50_000_00, 10_000_00)).toBe(40_000_00);
    expect(feeDue(10_000_00, 10_000_00)).toBeNull();
    expect(limitAfter(50_000_00)).toBe(1_00_000_00);
  });
  it('cleans up bank references', () => {
    expect(normaliseUtr(' hdfc-r5202611250001 ')).toEqual({ ok: true, value: 'HDFCR5202611250001' });
    expect(normaliseUtr('abc').ok).toBe(false);
  });
  it('tracks where the shop owner is in joining', () => {
    expect(joinStep(null, null)).toBe('register');
    expect(joinStep({ status: 'pending' }, null)).toBe('kyc_review');
    expect(joinStep({ status: 'approved' }, { fee_paid_paise: 0, limit_paise: 0, tier_id: null, open_claim: null, last_rejection: null })).toBe('pay_fee');
    expect(joinStep({ status: 'approved' }, { fee_paid_paise: 0, limit_paise: 0, tier_id: null, open_claim: { id: 'c', amount_paise: 1, utr: 'U', paid_on: '', claimed_at: '' }, last_rejection: null })).toBe('fee_check');
    expect(joinStep({ status: 'approved' }, { fee_paid_paise: 10_000_00, limit_paise: 20_000_00, tier_id: 't', open_claim: null, last_rejection: null })).toBe('ready');
  });
  it('the posting the database makes (migration 0013) is exactly core/ledger franchiseeFeePaid', () => {
    const e = franchiseeFeePaid({ franchiseeId: 'f', amount: 10_000_00, occurredAt: '2026-11-25T00:00:00Z', idempotencyKey: 'fee:c' });
    expect(e.kind).toBe('franchisee_fee_paid');
    expect(e.lines.map((l) => `${l.account.kind}:${l.side}:${l.paise}`)).toEqual(['escrow_cash:debit:1000000', 'franchisee_fee_held:credit:1000000']);
  });
});
