/**
 * Money is always whole paise (integers). ₹1 = 100 paise.
 * Percentages are basis points (bps): 1% = 100 bps, 50% = 5000 bps.
 * Using integers means rounding can never create or lose a rupee.
 */
export type Paise = number;
export type Bps = number;

export function assertPaise(value: number, label = 'amount'): Paise {
  if (!Number.isSafeInteger(value)) {
    throw new Error(`${label} must be a whole number of paise, got ${value}`);
  }
  return value;
}

export function rupees(r: number): Paise {
  const p = Math.round(r * 100);
  return assertPaise(p, 'rupees');
}

/** Share of an amount, rounded half-up to the nearest paisa. */
export function pctOf(amount: Paise, bps: Bps): Paise {
  assertPaise(amount);
  if (!Number.isInteger(bps) || bps < 0) throw new Error(`invalid bps ${bps}`);
  return Math.floor((amount * bps + 5000) / 10000);
}

export function formatINR(p: Paise): string {
  const sign = p < 0 ? '-' : '';
  const abs = Math.abs(p);
  const r = Math.floor(abs / 100);
  const ps = abs % 100;
  return `${sign}₹${r.toLocaleString('en-IN')}${ps ? '.' + String(ps).padStart(2, '0') : ''}`;
}
