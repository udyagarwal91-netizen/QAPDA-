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

export interface ReturnWindow { days: number; daysLeft: number; stage: 'open' | 'closing' | 'closed' }
/**
 * Where a piece on the shop's shelf stands in its 30-day window: 'closing' from day 25 (the alert day) — return or
 * replace it now if it is not selling; 'closed' from day 30 — no longer returnable.
 */
export function returnWindow(receivedAt: string, now: string): ReturnWindow {
  const days = Math.max(0, daysAtRetailer(receivedAt, now));
  const daysLeft = Math.max(0, RETURN_WINDOW_DAYS - days);
  return { days, daysLeft, stage: days >= RETURN_WINDOW_DAYS ? 'closed' : days >= ALERT_DAY ? 'closing' : 'open' };
}

/** A stock count is due when the last finished one is older than the cycle (default monthly, PRD 19.5). */
export const AUDIT_CYCLE_DAYS = 30;
export function auditDue(lastFinishedAt: string | null, now: string, cycleDays = AUDIT_CYCLE_DAYS): boolean {
  return !lastFinishedAt || daysAtRetailer(lastFinishedAt, now) >= cycleDays;
}
