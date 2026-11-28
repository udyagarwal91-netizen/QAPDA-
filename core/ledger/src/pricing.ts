import { Paise, Bps, pctOf, assertPaise } from './money';

/**
 * Franchisee model (PRD 17–18, as clarified by Param on 20 Nov 2026):
 * 1. Join: fee F buys 2F of goods at MRP. Brands are paid their rate (≤ 50% of MRP) from the fee,
 *    so QAPDA's money is covered from day one.
 * 2. Refill: the retailer restocks up to his limit and pays MRP minus his refill margin
 *    (configurable, e.g. 30% or 40%). QAPDA keeps refill price minus brand rate.
 * 3. Replace: slow for fast, within the limit, within 30 days. No money.
 * 4. Refund: return goods, get back half their MRP (all 2F returned → full fee back).
 * Online sales: QAPDA collects, keeps a cut agreed with the retailer, pays him the balance.
 */
export const BRAND_RATE_CAP_BPS: Bps = 5000; // brand rate ≤ 50% of MRP
export const DEFAULT_REFILL_MARGIN_BPS: Bps = 4000; // retailer earns 40% on refill by default
export const MIN_REFILL_MARGIN_BPS: Bps = 2000; // never below 20%
export const PURCHASE_POWER_MULTIPLE = 2; // fee × 2 = goods limit at MRP

export function validateBrandRate(mrp: Paise, brandRate: Paise): string | null {
  assertPaise(mrp, 'mrp');
  assertPaise(brandRate, 'brandRate');
  if (mrp <= 0) return 'MRP must be greater than zero';
  if (brandRate <= 0) return 'Brand rate must be greater than zero';
  if (brandRate * 10000 > mrp * BRAND_RATE_CAP_BPS) return 'Brand rate cannot exceed 50% of MRP';
  return null;
}

export function goodsLimit(fee: Paise): Paise {
  assertPaise(fee, 'fee');
  return fee * PURCHASE_POWER_MULTIPLE;
}

export interface RefillPrice {
  mrp: Paise;
  brandRate: Paise;
  retailerMargin: Paise;
  /** What the retailer pays to refill this piece. */
  refillPrice: Paise;
  /** What QAPDA keeps: refill price minus brand rate. Negative = QAPDA funds the gap (decision 0007). */
  qapdaShare: Paise;
}

/** Price of refilling one piece at a given retailer margin. */
export function refillPrice(mrp: Paise, brandRate: Paise, marginBps: Bps = DEFAULT_REFILL_MARGIN_BPS): RefillPrice {
  const err = validateBrandRate(mrp, brandRate);
  if (err) throw new Error(err);
  if (marginBps < MIN_REFILL_MARGIN_BPS) throw new Error('Refill margin cannot be below 20%');
  const retailerMargin = pctOf(mrp, marginBps);
  const price = mrp - retailerMargin;
  return { mrp, brandRate, retailerMargin, refillPrice: price, qapdaShare: price - brandRate };
}

export interface OnlineSplit {
  sellingPrice: Paise;
  qapdaCut: Paise;
  gatewayFee: Paise;
  toRetailer: Paise;
}

/**
 * Online sale: QAPDA keeps its agreed cut (configurable per retailer, category or campaign)
 * and the gateway fee; the retailer gets the balance.
 */
export function splitOnlineSale(sellingPrice: Paise, cutBps: Bps, gatewayFee: Paise): OnlineSplit {
  assertPaise(sellingPrice, 'sellingPrice');
  assertPaise(gatewayFee, 'gatewayFee');
  if (cutBps < 0 || cutBps > 10000) throw new Error('cut must be 0–100%');
  const qapdaCut = pctOf(sellingPrice, cutBps);
  // QAPDA pays the gateway fee out of its own cut (Param, 27 Nov 2026; decision 0027): the retailer gets price − cut.
  return { sellingPrice, qapdaCut, gatewayFee, toRetailer: sellingPrice - qapdaCut };
}
