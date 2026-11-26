/** Calls the inventory database functions (migration 0015). Each checks the caller. */
import type { RpcClient } from '../../auth/src/index';
import { issueBlock } from './serial';

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('inventory').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}

/** Makes `count` new serials on this device and registers them as printed pieces of the SKU. Returns the serials. */
export async function issueStickers(c: RpcClient, skuId: string, count: number): Promise<string[]> {
  const serials = issueBlock(count);
  await call<number>(c, 'issue_pieces', { sku: skuId, serials });
  return serials;
}
export const voidPiece = (c: RpcClient, serial: string, reason: string) => call<void>(c, 'void_piece', { piece: serial, reason });
