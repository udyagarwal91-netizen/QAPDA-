/**
 * Offline billing (PRD 19.3, decision 0026). While the network is down the counter rings up from a price pack kept on the
 * device and takes cash only; each bill gets its own reference and is sent once the network returns. The database checks
 * every piece again when it arrives and sets aside any bill it cannot record.
 */
import type { RpcClient } from '../../auth/src/index';
import type { Paise } from '../../ledger/src/index';
import type { RingUp } from './client';

export interface PackPiece { serial: string; label: string; code: string; hsn: string; gst_bps: number; price_paise: Paise }
export interface PackOwn { code: string; label: string; hsn: string; gst_bps: number; price_paise: Paise; stock: number }
export interface OfflinePack { made_at: string; shop: string; pieces: PackPiece[]; own: PackOwn[] }
export interface OfflineBill { ref: string; shop: string; codes: string[]; total_paise: Paise; sold_at: string; customer_phone?: string; labels: string[] }
export type SyncResult = { status: 'synced'; sale: string; invoice_no: string | null; total_paise: Paise; differs?: boolean } | { status: 'problem'; reason: string };

/** A pack older than this is not trusted for billing (prices or stock may have changed). */
export const PACK_MAX_AGE_HOURS = 48;

export function packFresh(pack: OfflinePack | null, now = Date.now()): boolean {
  return !!pack && now - Date.parse(pack.made_at) < PACK_MAX_AGE_HOURS * 3600_000;
}

/** Ring up one scan from the pack. `queued` = codes already in unsynced offline bills (those pieces are gone). */
export function ringUpOffline(pack: OfflinePack, scanned: string, queued: string[] = []): RingUp {
  const s = scanned.trim().toUpperCase().replace(/\s/g, '');
  const serial = s.replace(/-/g, '');
  const p = pack.pieces.find((x) => x.serial === serial);
  if (p) {
    if (queued.includes(p.serial)) return { ok: false, reason: 'This piece is already in an offline bill' };
    return { ok: true, kind: 'piece', serial: p.serial, id: p.serial, code: p.code, label: p.label, hsn: p.hsn, gst_bps: p.gst_bps, price_paise: p.price_paise };
  }
  const o = pack.own.find((x) => x.code.toUpperCase() === s);
  if (o) {
    const left = o.stock - queued.filter((c) => c.toUpperCase() === s).length;
    if (left <= 0) return { ok: false, reason: `${o.label} is out of stock` };
    return { ok: true, kind: 'own', serial: o.code, id: o.code, code: o.code, label: o.label, hsn: o.hsn, gst_bps: o.gst_bps, price_paise: o.price_paise, stock: left };
  }
  return { ok: false, reason: 'Not in your stock list on this phone (it was saved before you went offline)' };
}

/** A reference the device makes for an offline bill: shop-unique, safe to resend. */
export function offlineRef(now = new Date(), rand: () => number = Math.random): string {
  const ts = now.toISOString().replace(/[-:TZ.]/g, '').slice(0, 14);
  const tail = Array.from({ length: 6 }, () => '23456789ABCDEFGHJKMNPQRSTUVWXYZ'[Math.floor(rand() * 31)]).join('');
  return `OFF-${ts}-${tail}`;
}

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('pos').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}
export const OFFLINE_SWITCH = 'pos.offline';
export const offlinePack = (c: RpcClient, shopId: string) => call<OfflinePack>(c, 'offline_pack', { shop: shopId });
export const syncOfflineSale = (c: RpcClient, b: OfflineBill) =>
  call<SyncResult>(c, 'sync_offline_sale', { shop: b.shop, ref: b.ref, codes: b.codes, sold_at: b.sold_at, paid_paise: b.total_paise, customer_phone: b.customer_phone ?? null });
export const resolveOfflineProblem = (c: RpcClient, problemId: string, note: string) => call<void>(c, 'resolve_offline_problem', { problem: problemId, note });
