import { Paise, Bps, pctOf, assertPaise } from './money';

/** PRD Section 17 defaults. Overrides follow retailer > tier > brand/category > global. */
export const BRAND_RATE_CAP_BPS: Bps = 5000; // brand rate ≤ 50% of MRP
export const DEFAULT_QAPDA_MARGIN_BPS: Bps = 1000; // 10% of MRP
export const RETAILER_MARGIN_FLOOR_BPS: Bps = 2000; // never below 20% of MRP after QAPDA discounts

export interface PieceTerms {
  mrp: Paise;
  brandRate: Paise;
  qapdaMarginBps?: Bps;
}

export interface PriceBreakdown {
  mrp: Paise;
  brandRate: Paise;
  qapdaMargin: Paise;
  /** What the retailer owes QAPDA when the piece sells. */
  refillRate: Paise;
  /** MRP minus refill rate, before any discount. */
  retailerMarginAtMrp: Paise;
}

export function validateBrandRate(mrp: Paise, brandRate: Paise): string | null {
  assertPaise(mrp, 'mrp');
  assertPaise(brandRate, 'brandRate');
  if (mrp <= 0) return 'MRP must be greater than zero';
  if (brandRate <= 0) return 'Brand rate must be greater than zero';
  if (brandRate * 10000 > mrp * BRAND_RATE_CAP_BPS) return 'Brand rate cannot exceed 50% of MRP';
  return null;
}

export function priceBreakdown(t: PieceTerms): PriceBreakdown {
  const err = validateBrandRate(t.mrp, t.brandRate);
  if (err) throw new Error(err);
  const qapdaMargin = pctOf(t.mrp, t.qapdaMarginBps ?? DEFAULT_QAPDA_MARGIN_BPS);
  const refillRate = t.brandRate + qapdaMargin;
  return {
    mrp: t.mrp,
    brandRate: t.brandRate,
    qapdaMargin,
    refillRate,
    retailerMarginAtMrp: t.mrp - refillRate,
  };
}

export interface DiscountSplit {
  /** Customer discount taken from QAPDA's margin. */
  fromQapda: Paise;
  /** Customer discount taken from the retailer's margin (QAPDA campaign). */
  fromRetailer: Paise;
  /** Extra discount the retailer chose to give from his own margin. */
  retailerVoluntary?: Paise;
}

export interface SaleSplit {
  sellingPrice: Paise;
  brandRate: Paise;
  qapdaMargin: Paise;
  retailerMargin: Paise;
}

/**
 * Splits one brand-goods sale. Brand rate is never touched by a discount.
 * Throws if a QAPDA campaign would push the retailer below the 20% floor.
 */
export function splitBrandSale(t: PieceTerms, d: DiscountSplit = { fromQapda: 0, fromRetailer: 0 }): SaleSplit {
  const b = priceBreakdown(t);
  const voluntary = d.retailerVoluntary ?? 0;
  for (const [k, v] of [['fromQapda', d.fromQapda], ['fromRetailer', d.fromRetailer], ['retailerVoluntary', voluntary]] as const) {
    assertPaise(v, k);
    if (v < 0) throw new Error(`${k} cannot be negative`);
  }
  if (d.fromQapda > b.qapdaMargin) throw new Error('Discount from QAPDA exceeds QAPDA margin');
  const floor = pctOf(t.mrp, RETAILER_MARGIN_FLOOR_BPS);
  const afterCampaign = b.retailerMarginAtMrp - d.fromRetailer;
  if (afterCampaign < floor) {
    throw new Error('QAPDA campaign would take retailer margin below 20% of MRP');
  }
  const retailerMargin = afterCampaign - voluntary;
  if (retailerMargin < 0) throw new Error('Retailer discount exceeds his margin');
  return {
    sellingPrice: t.mrp - d.fromQapda - d.fromRetailer - voluntary,
    brandRate: b.brandRate,
    qapdaMargin: b.qapdaMargin - d.fromQapda,
    retailerMargin,
  };
}
