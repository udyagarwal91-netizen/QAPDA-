// Public interface of core/engage: the brand wallet (prepaid credits), AI listing and WhatsApp campaigns / bot (PRD 14.4, 7).
// Apps and other modules import only from here. The AI model and the WhatsApp provider are not connected yet: AI runs a
// built-in writer, and WhatsApp messages wait in an outbox (decision 0024).
import type { RpcClient } from '../../auth/src/index';
import type { Paise } from '../../ledger/src/index';

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('engage').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}

export type AiAction = 'ai_description' | 'ai_attributes' | 'ai_model_image' | 'ai_background';
export type RateKey = AiAction | 'whatsapp_message' | 'ad_day' | 'low_balance_paise';
export type Rates = Record<RateKey, Paise>;
export interface Wallet { balance_paise: Paise; rates: Rates; low: boolean }
export interface AiResult { job: string; status: 'done' | 'failed'; cost_paise: Paise;
  result: { title?: string; description?: string; bullets?: string[]; tags?: string[]; colours?: string[] | null; category?: string | null; note?: string } }

export const AI_LABEL: Record<AiAction, string> = {
  ai_description: 'Write title and description',
  ai_attributes: 'Fill colours and category',
  ai_model_image: 'Model photo from a flat-lay',
  ai_background: 'Clean white background',
};
export const RATE_LABEL: Record<RateKey, string> = { ...AI_LABEL, whatsapp_message: 'WhatsApp message (each)', ad_day: 'Sponsored placement (per day)', low_balance_paise: 'Low-balance alert below' };
export const MIN_RECHARGE: Paise = 50000;

export const rates = (c: RpcClient) => call<Rates>(c, 'rates', {});
export const wallet = (c: RpcClient, orgId: string) => call<Wallet>(c, 'wallet', { org: orgId });
export const recharge = (c: RpcClient, orgId: string, amount: Paise, method: 'upi' | 'card') =>
  call<{ recharge: string; payment: { id: string; test_mode: boolean } }>(c, 'recharge', { org: orgId, amount, pay_method: method });
export const aiRun = (c: RpcClient, orgId: string, productId: string, action: AiAction) => call<AiResult>(c, 'ai_run', { org: orgId, product: productId, action });
export const sendCampaign = (c: RpcClient, orgId: string | null, audience: 'shops' | 'customers', message: string) =>
  call<{ campaign: string; recipients: number; cost_paise: Paise }>(c, 'send_campaign', { org: orgId, audience, message });
export const botReply = (c: RpcClient, message: string, lat?: number, lng?: number) => call<string>(c, 'bot_reply', { message, lat: lat ?? null, lng: lng ?? null });
export const setRates = (c: RpcClient, r: Partial<Rates>) => call<void>(c, 'set_rates', { r });

/** What an action will cost, shown before the brand confirms (PRD 14.4: "cost shown before every action"). */
export function costBefore(w: Wallet, action: RateKey, count = 1): { cost: Paise; enough: boolean; after: Paise } {
  const cost = (w.rates[action] ?? 0) * count;
  return { cost, enough: w.balance_paise >= cost, after: w.balance_paise - cost };
}

/** Recharge amount in rupees typed by a person → paise, or an error message. */
export function rechargeProblem(rupees: string): string | null {
  if (!/^\d{1,7}$/.test(rupees.trim())) return 'Enter the amount in whole rupees';
  return Number(rupees) * 100 < MIN_RECHARGE ? 'Recharge at least ₹500' : null;
}

/** Test gateway only: confirm or fail a recharge payment (the live app opens Razorpay instead). */
export async function testPay(c: RpcClient, paymentId: string, paid: boolean): Promise<void> {
  const { error } = await c.schema('payments').rpc('test_decide', { payment: paymentId, paid });
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
}
export const WALLET_SWITCH = 'engage.wallet';
export const AI_SWITCH = 'engage.ai';
export const WHATSAPP_SWITCH = 'engage.whatsapp';
/** Today's WhatsApp summary text for the shop owner (also queued to WhatsApp each evening). */
export const mySummary = (c: RpcClient, shopId: string) => call<string>(c, 'my_summary', { shop: shopId });

// Sponsored placements (PRD 14.4; decision 0036): charged per day from the wallet; views counted, never charged.
export type AdPlace = 'customer' | 'shop' | 'both';
export const AD_PLACE_LABEL: Record<AdPlace, string> = { customer: 'Customer app', shop: 'Shops\' Store OS catalogue', both: 'Both' };
export const ADS_SWITCH = 'engage.ads';
export interface AdCampaign { id: string; product_id: string; placement: AdPlace; days: number; day_rate_paise: Paise; status: 'active' | 'paused' | 'ended' | 'stopped'; impressions: number; note: string | null; created_at: string }
export const startAd = (c: RpcClient, orgId: string, productId: string, place: AdPlace, days: number) =>
  call<{ campaign: string; day_rate_paise: Paise; days: number }>(c, 'start_ad', { org: orgId, product: productId, placement: place, days });
export const stopAd = (c: RpcClient, campaignId: string) => call<void>(c, 'stop_ad', { campaign: campaignId });
export const sponsored = (c: RpcClient, place: 'customer' | 'shop') => call<Array<{ campaign: string; product_id: string }>>(c, 'sponsored', { place });
export const countViews = (c: RpcClient, campaignIds: string[]) => (campaignIds.length ? call<void>(c, 'count_views', { campaigns: campaignIds.slice(0, 20) }) : Promise.resolve());
