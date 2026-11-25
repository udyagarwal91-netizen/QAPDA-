/** MRP approval (PRD 14.1, 17.3). QAPDA fixes the MRP; the brand rate must stay at most half of it. */
import { formatINR, validateBrandRate, type Paise } from '../../ledger/src/index';

export interface CompetitorRef { brand: string; product?: string; mrp_paise?: number; url?: string }

export type MrpCheck = { ok: true } | { ok: false; message: string };
export function checkMrpDecision(mrp: Paise, brandRate: Paise): MrpCheck {
  const err = validateBrandRate(mrp, brandRate);
  if (err === 'Brand rate cannot exceed 50% of MRP') {
    return { ok: false, message: `MRP ${formatINR(mrp)} is too low for the brand rate of ${formatINR(brandRate)} — the brand rate must be at most half the MRP. Ask the brand to lower its rate.` };
  }
  return err ? { ok: false, message: err } : { ok: true };
}

/** Brand rate as a share of MRP, e.g. 4008 bps for ₹200 on ₹499. */
export function brandShareBps(mrp: Paise, brandRate: Paise): number {
  return Math.floor((brandRate * 10000) / mrp);
}
