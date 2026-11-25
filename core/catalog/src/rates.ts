/**
 * Refill-margin rules (PRD 17.2; decision 0007). The database (`catalog.refill_margin`) is the source of truth;
 * this mirror lets screens preview which rule applies and format percentages without floats.
 */
import { BRAND_RATE_CAP_BPS, MIN_REFILL_MARGIN_BPS, type Bps } from '../../ledger/src/index';

export type RateLevel = 'retailer' | 'tier' | 'category' | 'brand' | 'global';
/** Most specific first. Category beats brand (decision 0007). */
export const RATE_PRIORITY: RateLevel[] = ['retailer', 'tier', 'category', 'brand', 'global'];
export const RATE_LEVEL_LABEL: Record<RateLevel, string> = {
  retailer: 'Individual retailer', tier: 'Fee tier', category: 'Category', brand: 'Brand', global: 'Global default',
};
export const MAX_REFILL_MARGIN_BPS: Bps = 10000;

export interface RateRule { scope: RateLevel; scope_ref: string; bps: number | null; starts_at: string; seq: number }
export interface MarginContext { retailer?: string; tier?: string; category?: string; brand?: string }

/** The rule in force for each level/target at `at` (latest start, then latest entry), same as the database. */
export function ruleInForce(rules: RateRule[], level: RateLevel, ref: string, at: string): RateRule | undefined {
  const t = Date.parse(at);
  return rules
    .filter((r) => r.scope === level && r.scope_ref === ref && Date.parse(r.starts_at) <= t)
    .sort((a, b) => Date.parse(b.starts_at) - Date.parse(a.starts_at) || b.seq - a.seq)[0];
}

export function resolveRefillMargin(rules: RateRule[], ctx: MarginContext, at: string): { bps: number; level: RateLevel } {
  const refs: Record<RateLevel, string | undefined> = {
    retailer: ctx.retailer, tier: ctx.tier, category: ctx.category?.trim().toLowerCase(), brand: ctx.brand, global: '',
  };
  for (const level of RATE_PRIORITY) {
    const ref = refs[level];
    if (ref === undefined) continue;
    const r = ruleInForce(rules, level, ref, at);
    if (r && r.bps !== null) return { bps: r.bps, level };
  }
  throw new Error('No global refill margin is set');
}

/** "37.5" or "37.5%" → 3750 bps, using whole numbers only (no floating point). */
export function percentToBps(text: string): number | null {
  const m = text.trim().replace(/%$/, '').trim().match(/^(\d{1,3})(?:\.(\d{1,2}))?$/);
  if (!m) return null;
  return Number(m[1]) * 100 + Number((m[2] ?? '').padEnd(2, '0'));
}

export function formatBps(bps: number): string {
  const whole = Math.floor(bps / 100);
  const frac = bps % 100;
  return frac ? `${whole}.${String(frac).padStart(2, '0').replace(/0$/, '')}%` : `${whole}%`;
}

export type MarginCheck = { ok: true; warning?: string } | { ok: false; message: string };
/** 20% minimum (PRD 17.1). Above 50% QAPDA pays brands at the cap the difference (decision 0007). */
export function checkRefillMargin(bps: number): MarginCheck {
  if (!Number.isInteger(bps) || bps < MIN_REFILL_MARGIN_BPS) return { ok: false, message: 'The refill margin cannot be below 20%' };
  if (bps > MAX_REFILL_MARGIN_BPS) return { ok: false, message: 'The refill margin cannot be above 100%' };
  if (bps > 10000 - BRAND_RATE_CAP_BPS) {
    return { ok: true, warning: `Above 50%: for brands whose rate is near half the MRP, the refill price falls below the brand rate and QAPDA pays the difference.` };
  }
  return { ok: true };
}
