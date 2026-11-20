/**
 * Offline scan queue (Architecture Section 6; inventory-qr SPEC "B2B core slice").
 * Shops and packing floors lose signal. Every scan is saved on the device first with the time it
 * happened, then sent in batches when the phone is back online. Each scan carries its own id, so a
 * batch sent twice (timeout, retry) is stored once: the database refuses a second copy
 * (unique device_id + client_scan_id, migration 0007).
 *
 * The queue never decides whether a scan is allowed (that is the server's job, with the stock
 * rules). It only refuses things that can never be right: unreadable QR, and the same piece
 * scanned twice for the same action in a row.
 */
import { parseScan } from './serial';

export const SCAN_ACTIONS = [
  'pack', 'seal', 'dispatch', 'receive', 'spot_check', 'pos_sale', 'pick', 'rider_pickup',
  'deliver', 'customer_return', 'retailer_return', 'replace', 'audit', 'reprint',
] as const;
export type ScanAction = (typeof SCAN_ACTIONS)[number];

export interface QueuedScan {
  clientScanId: string;
  deviceId: string;
  orgId: string;
  userId?: string;
  action: ScanAction;
  pieceSerial?: string;
  boxSerial?: string;
  scannedAt: string; // ISO, device clock
  state: 'pending' | 'synced' | 'rejected';
  reason?: string; // why the server rejected it
}

/** Where the device keeps the queue (AsyncStorage / SQLite on the phone; memory in tests). */
export interface QueueStore {
  load(): Promise<QueuedScan[]>;
  save(scans: QueuedScan[]): Promise<void>;
}

export function memoryStore(initial: QueuedScan[] = []): QueueStore {
  let data = initial.map((s) => ({ ...s }));
  return {
    load: async () => data.map((s) => ({ ...s })),
    save: async (scans) => { data = scans.map((s) => ({ ...s })); },
  };
}

export type AddResult =
  | { ok: true; scan: QueuedScan }
  | { ok: false; reason: 'unreadable' | 'duplicate'; message: string };

export interface QueueOptions {
  deviceId: string;
  orgId: string;
  userId?: string;
  newId?: () => string;
  /** Synced scans older than this are dropped from the device (default 7 days). */
  keepSyncedMs?: number;
}

/** What the sync step sends to the server and what the server answers per scan. */
export type SyncResponse = Array<{ clientScanId: string; result: 'accepted' | 'rejected'; reason?: string }>;
export type SendBatch = (scans: QueuedScan[]) => Promise<SyncResponse>;

export class ScanQueue {
  private readonly newId: () => string;
  constructor(private readonly store: QueueStore, private readonly opts: QueueOptions) {
    this.newId = opts.newId ?? (() => globalThis.crypto.randomUUID());
  }

  /** Records a scan on the device. `text` is what the camera read (link or bare serial). */
  async add(text: string, action: ScanAction, scannedAt: string): Promise<AddResult> {
    const parsed = parseScan(text);
    if (!parsed) return { ok: false, reason: 'unreadable', message: 'Not a QAPDA QR or serial' };
    const scans = await this.store.load();
    const last = [...scans].reverse().find((s) => s.action === action);
    const serial = parsed.serial;
    if (last && (last.pieceSerial ?? last.boxSerial) === serial) {
      return { ok: false, reason: 'duplicate', message: `${serial} was just scanned` };
    }
    const scan: QueuedScan = {
      clientScanId: this.newId(),
      deviceId: this.opts.deviceId,
      orgId: this.opts.orgId,
      ...(this.opts.userId ? { userId: this.opts.userId } : {}),
      action,
      ...(parsed.type === 'box' ? { boxSerial: serial } : { pieceSerial: serial }),
      scannedAt,
      state: 'pending',
    };
    scans.push(scan);
    await this.store.save(scans);
    return { ok: true, scan };
  }

  async pending(): Promise<QueuedScan[]> {
    return (await this.store.load()).filter((s) => s.state === 'pending');
  }

  async rejected(): Promise<QueuedScan[]> {
    return (await this.store.load()).filter((s) => s.state === 'rejected');
  }

  /**
   * Sends pending scans oldest first, in batches. Stops at the first network failure and leaves
   * the rest pending; a later call picks up from there. Returns how many were sent.
   */
  async sync(send: SendBatch, now: string, batchSize = 200): Promise<{ sent: number; failed: boolean }> {
    let sent = 0;
    for (;;) {
      const scans = await this.store.load();
      const batch = scans
        .filter((s) => s.state === 'pending')
        .sort((a, b) => Date.parse(a.scannedAt) - Date.parse(b.scannedAt))
        .slice(0, batchSize);
      if (!batch.length) break;
      let response: SyncResponse;
      try {
        response = await send(batch);
      } catch {
        return { sent, failed: true };
      }
      const byId = new Map(response.map((r) => [r.clientScanId, r]));
      for (const s of scans) {
        const r = byId.get(s.clientScanId);
        if (!r) continue;
        s.state = r.result === 'accepted' ? 'synced' : 'rejected';
        if (r.reason) s.reason = r.reason;
      }
      await this.store.save(scans);
      const answered = batch.filter((s) => byId.has(s.clientScanId)).length;
      sent += answered;
      if (answered < batch.length) return { sent, failed: true }; // server answered part; retry later
    }
    await this.prune(now);
    return { sent, failed: false };
  }

  /** Drops synced scans older than the keep period. Pending and rejected scans are never dropped. */
  private async prune(now: string) {
    const keep = this.opts.keepSyncedMs ?? 7 * 864e5;
    const cutoff = Date.parse(now) - keep;
    const scans = await this.store.load();
    const kept = scans.filter((s) => s.state !== 'synced' || Date.parse(s.scannedAt) >= cutoff);
    if (kept.length !== scans.length) await this.store.save(kept);
  }
}

/**
 * Server side: scans from many devices arrive late and out of order. Drops repeats of the same
 * (device, clientScanId) and returns them in the order they happened on the floor.
 */
export function orderForApply(scans: QueuedScan[]): QueuedScan[] {
  const seen = new Set<string>();
  const out: QueuedScan[] = [];
  for (const s of scans) {
    const key = `${s.deviceId}\u0000${s.clientScanId}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(s);
  }
  return out.sort(
    (a, b) => Date.parse(a.scannedAt) - Date.parse(b.scannedAt) || a.clientScanId.localeCompare(b.clientScanId),
  );
}
