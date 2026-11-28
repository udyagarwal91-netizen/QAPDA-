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

// Shop stock and stock count (migration 0019).
export interface ShelfPiece { serial: string; status: string; received_at: string; brand: string;
  sku: { id: string; code: string; product: string; colour: string | null; size: string; mrp_paise: number } }
export type AuditScan = { ok: false; reason: string; found: number } | { ok: true; serial: string; found: number; in_stock: number; sku: ShelfPiece['sku'] };
export const shopStock = (c: RpcClient, shopId: string) => call<ShelfPiece[]>(c, 'shop_stock', { shop: shopId });
export const startAudit = (c: RpcClient, shopId: string) => call<string>(c, 'start_audit', { shop: shopId });
export const auditScan = (c: RpcClient, auditId: string, piece: string) => call<AuditScan>(c, 'audit_scan', { audit: auditId, piece });
export const auditMissing = (c: RpcClient, auditId: string) => call<Array<{ serial: string; sku: ShelfPiece['sku'] }>>(c, 'audit_missing', { audit: auditId });
export const finishAudit = (c: RpcClient, auditId: string) => call<{ in_stock: number; found: number; missing: string[] }>(c, 'finish_audit', { audit: auditId });
export const abandonAudit = (c: RpcClient, auditId: string) => call<void>(c, 'abandon_audit', { audit: auditId });

// Reports (migration 0024).
export interface ConsignmentRow { shop: string; shop_id: string; pieces: number; mrp_paise: number; brand_paise: number; returnable: number; closing: number; past30: number; sold: number; on_the_way: number }
export interface StockAgeRow { shop: string; brand: string; d0_10: number; d10_25: number; d25_30: number; d30_plus: number; mrp_paise: number }
export const consignment = (c: RpcClient, brandId: string) => call<ConsignmentRow[]>(c, 'consignment', { brand: brandId });
export const stockAge = (c: RpcClient) => call<StockAgeRow[]>(c, 'stock_age', {});
