/**
 * Re-boxing on return (PRD 18, 19.5, 16.5; inventory-qr SPEC "B2B core slice").
 * The retailer scans each piece he is sending back into a return box. Every piece is checked with
 * the same rule as a single return (canReturnToBrand): his own piece, in stock, QR intact, fewer
 * than 30 full days since he received it — measured at the moment he scans it into the box.
 * The box can be sealed only when every scanned piece is accepted; refused pieces must be taken out.
 * The piece QR is the truth, the box is a container (PRD 16.5): pieces from several original boxes, and
 * several brands, may share one return box (docs/OPEN-QUESTIONS.md #2, default yes). The return box gets a
 * new serial; the original box record is closed (status `emptied`, the PRD's "Unpacked").
 * When the box reaches the other end it is inspected against what was packed.
 */
import { canReturnToBrand, type PieceState } from './returns';

export interface ReturnCandidate extends PieceState {
  brandOrgId: string;
  skuCode: string;
}

export interface ReturnBoxResult {
  ok: boolean; // can be sealed
  accepted: Array<{ serial: string; brandOrgId: string; skuCode: string }>;
  rejected: Array<{ serial: string; reason: string }>;
  duplicates: string[];
  perBrand: Record<string, number>; // brand org id → accepted pieces
  flagToAdmin: string[]; // another retailer's pieces: logged and flagged to admin (PRD 16.7)
}

export function packReturnBox(
  retailerOrgId: string,
  now: string,
  scans: Array<{ serial: string; qrIntact: boolean }>,
  lookup: (serial: string) => ReturnCandidate | undefined,
): ReturnBoxResult {
  const seen = new Set<string>();
  const res: ReturnBoxResult = { ok: false, accepted: [], rejected: [], duplicates: [], perBrand: {}, flagToAdmin: [] };
  for (const s of scans) {
    if (seen.has(s.serial)) { res.duplicates.push(s.serial); continue; }
    seen.add(s.serial);
    const piece = lookup(s.serial);
    if (!piece) { res.rejected.push({ serial: s.serial, reason: 'Unknown piece' }); continue; }
    const check = canReturnToBrand(piece, retailerOrgId, now, s.qrIntact);
    if (!check.ok) {
      res.rejected.push({ serial: s.serial, reason: check.reason });
      if (piece.holderOrgId !== retailerOrgId) res.flagToAdmin.push(s.serial);
      continue;
    }
    res.accepted.push({ serial: s.serial, brandOrgId: piece.brandOrgId, skuCode: piece.skuCode });
    res.perBrand[piece.brandOrgId] = (res.perBrand[piece.brandOrgId] ?? 0) + 1;
  }
  res.ok = res.accepted.length > 0 && !res.rejected.length && !res.duplicates.length;
  return res;
}

export interface InspectionResult {
  ok: boolean;
  received: string[];
  missing: string[]; // packed but not in the box on arrival
  extra: string[]; // in the box but not packed into it
  damagedQr: string[]; // arrived with the QR damaged
}

/** At the receiving end: scan every piece in the return box and compare with what was packed. */
export function inspectReturnBox(
  packed: string[],
  scanned: Array<{ serial: string; qrIntact: boolean }>,
): InspectionResult {
  const expected = new Set(packed);
  const got = new Set<string>();
  const extra: string[] = [];
  const damagedQr: string[] = [];
  for (const s of scanned) {
    if (got.has(s.serial)) continue;
    got.add(s.serial);
    if (!expected.has(s.serial)) extra.push(s.serial);
    if (!s.qrIntact) damagedQr.push(s.serial);
  }
  const received = packed.filter((s) => got.has(s));
  const missing = packed.filter((s) => !got.has(s));
  return { ok: !missing.length && !extra.length && !damagedQr.length, received, missing, extra, damagedQr };
}
