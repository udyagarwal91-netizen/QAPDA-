/** Calls the catalog database functions (migration 0011). Each checks the caller and writes an audit event. */
import type { RpcClient } from '../../auth/src/index';

async function call<T>(c: RpcClient, schema: string, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema(schema).rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}

export const decideMrp = (c: RpcClient, skuId: string, decision: 'approved' | 'rejected', finalMrpPaise: number | null, note: string) =>
  call<void>(c, 'catalog', 'decide_mrp', { sku: skuId, decision, final_mrp: finalMrpPaise, decision_note: note });

/** bps null removes an override (not allowed for the global margin). */
export const setRefillMargin = (c: RpcClient, level: string, ref: string, bps: number | null, note: string) =>
  call<string>(c, 'catalog', 'set_refill_margin', { rule_scope: level, ref, new_bps: bps, reason: note });
