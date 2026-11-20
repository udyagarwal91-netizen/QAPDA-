/**
 * 30-day SOR window (PRD 18, 19.5, 16.5): a piece can be returned or replaced only
 * within 30 days of receipt at the retailer, measured from its QR record, with the
 * QR sticker intact. Day 25 alert; day 30 the piece closes and is settled to the brand.
 */
export const RETURN_WINDOW_DAYS = 30;
export const ALERT_DAY = 25;
const DAY = 864e5;

export interface PieceState {
  serial: string;
  holderOrgId: string;
  receivedAt: string | null; // ISO; null = not yet received by a retailer
  status: 'printed' | 'packed' | 'dispatched' | 'received' | 'sold' | 'returned' | 'closed';
}

export function daysAtRetailer(receivedAt: string, now: string): number {
  return Math.floor((Date.parse(now) - Date.parse(receivedAt)) / DAY);
}

export type ReturnCheck = { ok: true } | { ok: false; reason: string };

export function canReturnToBrand(
  p: PieceState,
  retailerOrgId: string,
  now: string,
  qrIntact: boolean,
): ReturnCheck {
  if (!qrIntact) return { ok: false, reason: 'QR missing or damaged: not accepted for return' };
  if (p.holderOrgId !== retailerOrgId) return { ok: false, reason: 'Piece belongs to another retailer' };
  if (p.status !== 'received') return { ok: false, reason: `Piece is ${p.status}, not in stock` };
  if (!p.receivedAt) return { ok: false, reason: 'Piece has no receipt date' };
  if (daysAtRetailer(p.receivedAt, now) >= RETURN_WINDOW_DAYS) {
    return { ok: false, reason: 'Past the 30-day return window' };
  }
  return { ok: true };
}

/** What the daily job does with a piece today. */
export function dailyClock(p: PieceState, now: string): 'none' | 'alert' | 'close' {
  if (!p.receivedAt || (p.status !== 'received' && p.status !== 'sold')) return 'none';
  const d = daysAtRetailer(p.receivedAt, now);
  if (d >= RETURN_WINDOW_DAYS) return 'close';
  if (d === ALERT_DAY) return 'alert';
  return 'none';
}
