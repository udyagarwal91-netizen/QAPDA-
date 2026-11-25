/**
 * Receive by box (PRD 16.3; inventory-qr SPEC "B2B core slice").
 * The retailer scans the box QR once and every piece in it is received: the piece now sits with him
 * and its 30-day return clock starts at that moment. He may scan a few pieces as a spot check, and
 * may report pieces that are missing from the box — those are not received (no clock, not his stock)
 * and are raised as a discrepancy to admin and the brand (admin decides within 7 days, specs/admin).
 * A box scanned at the wrong retailer is refused and the brand and admin are alerted (PRD 16.7).
 * A box missing from a multi-box order is a discrepancy to admin and the brand (PRD 16.3).
 */
export type AlertTo = 'admin' | 'brand';
export type BoxStatus = 'created' | 'sealed' | 'dispatched' | 'received' | 'opened' | 'emptied' | 'inspected';

export interface BoxState {
  serial: string;
  kind: 'dispatch' | 'return';
  status: BoxStatus;
  /** Franchisee the box is going to (dispatch boxes), or the brand (return boxes). */
  addressedTo: string | null;
}

export interface BoxPiece {
  serial: string;
  skuCode: string;
  status: string;
}

export type ReceiveResult =
  | { ok: false; reason: string; alert?: AlertTo[] }
  | {
      ok: true;
      receivedAt: string;
      received: string[]; // pieces now with the retailer, clock started
      missing: string[]; // reported missing by the retailer: not received
      skipped: Array<{ serial: string; status: string }>; // in the box record but not in transit (e.g. void)
      alert: AlertTo[]; // who must be told (missing or skipped pieces → admin and brand)
    };

export function receiveBox(
  box: BoxState,
  pieces: BoxPiece[],
  retailerOrgId: string,
  now: string,
  reportedMissing: string[] = [],
): ReceiveResult {
  if (box.kind !== 'dispatch') return { ok: false, reason: 'This is a return box, not a delivery' };
  if (box.status === 'received' || box.status === 'opened' || box.status === 'emptied') {
    return { ok: false, reason: 'Box already received' };
  }
  if (box.status !== 'dispatched') return { ok: false, reason: `Box is ${box.status}, not yet dispatched` };
  if (box.addressedTo !== retailerOrgId) {
    return { ok: false, reason: 'Box is addressed to another retailer', alert: ['brand', 'admin'] };
  }
  const inBox = new Set(pieces.map((p) => p.serial));
  const notInBox = reportedMissing.filter((s) => !inBox.has(s));
  if (notInBox.length) return { ok: false, reason: `Not in this box: ${notInBox.join(', ')}` };
  const missing = new Set(reportedMissing);
  const received: string[] = [];
  const skipped: Array<{ serial: string; status: string }> = [];
  for (const p of pieces) {
    if (missing.has(p.serial)) continue;
    if (p.status !== 'dispatched') skipped.push({ serial: p.serial, status: p.status });
    else received.push(p.serial);
  }
  const alert: AlertTo[] = missing.size || skipped.length ? ['admin', 'brand'] : [];
  return { ok: true, receivedAt: now, received, missing: [...missing], skipped, alert };
}

/** Boxes of a multi-box order not yet received — each is a discrepancy to admin and the brand. */
export function boxesNotReceived(orderBoxes: BoxState[]): string[] {
  return orderBoxes
    .filter((b) => b.kind === 'dispatch' && b.status !== 'received' && b.status !== 'opened' && b.status !== 'emptied')
    .map((b) => b.serial);
}

export interface SpotCheck {
  ok: boolean;
  matched: string[];
  notInThisBox: string[]; // scanned but belongs elsewhere — wrong box or mix-up
  duplicates: string[];
}

/** Retailer scans some pieces from an opened box to confirm they belong to it. */
export function spotCheck(pieces: BoxPiece[], scanned: string[]): SpotCheck {
  const inBox = new Set(pieces.map((p) => p.serial));
  const seen = new Set<string>();
  const matched: string[] = [];
  const notInThisBox: string[] = [];
  const duplicates: string[] = [];
  for (const s of scanned) {
    if (seen.has(s)) { duplicates.push(s); continue; }
    seen.add(s);
    (inBox.has(s) ? matched : notInThisBox).push(s);
  }
  return { ok: notInThisBox.length === 0, matched, notInThisBox, duplicates };
}
