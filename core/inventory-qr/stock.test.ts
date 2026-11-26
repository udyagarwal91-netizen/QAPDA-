import { describe, it, expect } from 'vitest';
import { auditDue, returnWindow } from './src';

describe('returnWindow (day 25 warns, day 30 closes)', () => {
  const now = '2026-11-26T10:00:00Z';
  it('open, closing, closed', () => {
    expect(returnWindow('2026-11-20T10:00:00Z', now)).toEqual({ days: 6, daysLeft: 24, stage: 'open' });
    expect(returnWindow('2026-11-01T10:00:00Z', now)).toEqual({ days: 25, daysLeft: 5, stage: 'closing' });
    expect(returnWindow('2026-10-28T10:00:00Z', now)).toEqual({ days: 29, daysLeft: 1, stage: 'closing' });
    expect(returnWindow('2026-10-27T10:00:00Z', now)).toEqual({ days: 30, daysLeft: 0, stage: 'closed' });
  });
});

describe('auditDue (monthly)', () => {
  it('due when never counted or over 30 days ago', () => {
    expect(auditDue(null, '2026-11-26T10:00:00Z')).toBe(true);
    expect(auditDue('2026-11-01T10:00:00Z', '2026-11-26T10:00:00Z')).toBe(false);
    expect(auditDue('2026-10-27T10:00:00Z', '2026-11-26T10:00:00Z')).toBe(true);
  });
});
