/**
 * The shop's own products (PRD 19.4; migration 0018). The shop sets its own price; QAPDA's prices apply only to brand goods.
 * Checks here mirror the database's (catalog.save_own_item) so the form can explain a problem before saving.
 */
import type { RpcClient } from '../../auth/src/index';
import type { Paise } from '../../ledger/src/index';

export const OWN_GST_RATES = [0, 500, 1200, 1800, 2800] as const;
export interface OwnItemInput {
  name: string; colour?: string; size?: string; hsn: string; gst_bps: number;
  price_paise: Paise; mrp_paise?: Paise | null; code?: string; stock?: number; active?: boolean;
}
export interface OwnItem { id: string; code: string; colour: string | null; size: string | null; price_paise: Paise; mrp_paise: Paise | null; stock: number; active: boolean;
  products: { name: string; hsn: string; gst_bps: number } }

/** Rupees typed by a person → paise. "99", "99.5", "1,299.00" → 9900, 9950, 129900; anything else → null. */
export function rupeesToPaise(text: string): Paise | null {
  const t = text.replace(/[,\s₹]/g, '');
  if (!/^\d{1,7}(\.\d{1,2})?$/.test(t)) return null;
  const [r, p = ''] = t.split('.');
  return Number(r) * 100 + Number(p.padEnd(2, '0'));
}

/** Problems with an own item, in plain words (empty = fine). */
export function ownItemProblems(i: OwnItemInput): string[] {
  const out: string[] = [];
  const name = i.name.trim();
  if (name.length < 2 || name.length > 80) out.push('Give the product a name (2–80 letters)');
  if (!/^\d{4,8}$/.test(i.hsn.trim())) out.push('HSN code is 4 to 8 digits (on your purchase bill)');
  if (!(OWN_GST_RATES as readonly number[]).includes(i.gst_bps)) out.push('Choose GST: 0%, 5%, 12%, 18% or 28%');
  if (!Number.isInteger(i.price_paise) || i.price_paise <= 0) out.push('Enter your selling price');
  if (i.mrp_paise != null && i.price_paise > i.mrp_paise) out.push('Selling price cannot be more than the MRP');
  const code = (i.code ?? '').toUpperCase().replace(/\s/g, '');
  if (code && !/^[A-Z0-9-]{4,32}$/.test(code)) out.push('Barcode can have letters, digits and dashes (4–32)');
  if (i.stock != null && (!Number.isInteger(i.stock) || i.stock < 0)) out.push('Opening stock must be a whole number');
  return out;
}

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('catalog').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}
export const saveOwnItem = (c: RpcClient, shopId: string, itemId: string | null, item: OwnItemInput) =>
  call<string>(c, 'save_own_item', { shop: shopId, item_id: itemId, details: item });
export const adjustOwnStock = (c: RpcClient, shopId: string, itemId: string, change: number, reason?: string) =>
  call<number>(c, 'adjust_own_stock', { shop: shopId, item: itemId, change, reason: reason ?? null });
export const OWN_PRODUCTS_SWITCH = 'pos.own_products';

// QAPDA's suggested online price and the quality watch (PRD 19.4, 17.3; decision 0030).
export const suggestOnlinePrice = (c: RpcClient, itemId: string, paise: number, note: string) => call<void>(c, 'suggest_online_price', { item: itemId, paise, note });
/** The shop decides: accept (its price becomes QAPDA's suggestion) or keep its own. Returns the price now. */
export const answerPriceSuggestion = (c: RpcClient, itemId: string, accept: boolean) => call<number>(c, 'answer_price_suggestion', { item: itemId, accept });
export const pauseOwnOnline = (c: RpcClient, itemId: string, pause: boolean, reason: string) => call<void>(c, 'pause_own_online', { item: itemId, pause, reason_text: reason });

// QAPDA campaigns as the shop sees them; own goods opted in or out (PRD 17.3; decision 0031).
export interface ShopCampaign { id: string; name: string; scope: 'all' | 'category' | 'brand'; scope_ref: string | null; discount_bps: number; starts_at: string; ends_at: string | null; live: boolean; own_goods_in: boolean; own_goods_allowed: boolean }
export const myCampaigns = (c: RpcClient, shopId: string) => call<ShopCampaign[]>(c, 'my_campaigns', { shop: shopId });
export const campaignOptin = (c: RpcClient, shopId: string, ruleId: string, optIn: boolean) => call<void>(c, 'campaign_optin', { shop: shopId, rule: ruleId, opt_in: optIn });
