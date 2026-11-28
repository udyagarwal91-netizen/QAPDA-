/** Offline billing on this device: the price pack, the queue of unsent bills, and sending them (decision 0026). */
import AsyncStorage from '@react-native-async-storage/async-storage';
import { offlinePack, syncOfflineSale, type OfflineBill, type OfflinePack, type SyncResult } from '@qapda/pos';
import { rpc } from './supabase';

const PACK = (shop: string) => `qapda.offline.pack.${shop}`;
const QUEUE = 'qapda.offline.queue';
const DONE = 'qapda.offline.done';

async function read<T>(k: string, d: T): Promise<T> { try { const v = await AsyncStorage.getItem(k); return v ? (JSON.parse(v) as T) : d; } catch { return d; } }
async function write(k: string, v: unknown) { try { await AsyncStorage.setItem(k, JSON.stringify(v)); } catch { /* storage full or blocked */ } }

export const getPack = (shop: string) => read<OfflinePack | null>(PACK(shop), null);
export async function refreshPack(shop: string): Promise<OfflinePack | null> {
  try { const p = await offlinePack(rpc(), shop); await write(PACK(shop), p); return p; } catch { return getPack(shop); }
}
export const queued = () => read<OfflineBill[]>(QUEUE, []);
export async function addBill(b: OfflineBill) { await write(QUEUE, [...(await queued()), b]); }
/** Results of bills already sent (kept so the shop can see what happened to each). */
export const sentBills = () => read<Array<OfflineBill & { result: SyncResult; sent_at: string }>>(DONE, []);

/** Send every queued bill, oldest first. A bill stays queued only if the network failed. */
export async function syncAll(): Promise<{ sent: number; problems: number; left: number }> {
  const q = await queued(); let sent = 0; let problems = 0; const left: OfflineBill[] = [];
  const done = await sentBills();
  for (const b of q) {
    try {
      const r = await syncOfflineSale(rpc(), b);
      done.unshift({ ...b, result: r, sent_at: new Date().toISOString() });
      if (r.status === 'synced') sent += 1; else problems += 1;
    } catch (e) {
      const m = e instanceof Error ? e.message : '';
      if (/fetch|network|Failed|timeout/i.test(m) || !m) left.push(b);
      else { done.unshift({ ...b, result: { status: 'problem', reason: m }, sent_at: new Date().toISOString() }); problems += 1; }
    }
  }
  await write(QUEUE, left); await write(DONE, done.slice(0, 200));
  return { sent, problems, left: left.length };
}

export function isOnline(): boolean {
  return typeof navigator === 'undefined' || navigator.onLine !== false;
}
