/** Calls the POS database functions (migration 0017). Each checks who is calling and works out every price itself. */
import type { RpcClient } from '../../auth/src/index';
import type { Paise } from '../../ledger/src/index';

async function call<T>(c: RpcClient, schema: string, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema(schema).rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}

export type PayMethod = 'cash' | 'upi' | 'card';
export type RingUp =
  | { ok: false; reason: string }
  | { ok: true; kind: 'piece' | 'own'; serial: string; id: string; code: string; label: string; hsn: string; gst_bps: number; price_paise: Paise; stock?: number };
export interface GatewayPayment { id: string; amount_paise: Paise; method: 'upi' | 'card'; gateway: 'mock' | 'razorpay'; gateway_order_id: string; test_mode: boolean }
export interface SaleResult { sale: string; status: 'completed' | 'awaiting_payment'; total_paise: Paise; payment?: GatewayPayment }
export interface ReturnResult { return: string; credit_note_no: string; amount_paise: Paise }

export const ringUp = (c: RpcClient, shopId: string, piece: string) => call<RingUp>(c, 'pos', 'ring_up', { shop: shopId, piece });
export const createSale = (c: RpcClient, shopId: string, pieces: string[], method: PayMethod, customerPhone?: string) =>
  call<SaleResult>(c, 'pos', 'create_sale', { shop: shopId, pieces, pay_method: method, customer_phone: customerPhone || null });
export const cancelSale = (c: RpcClient, saleId: string) => call<void>(c, 'pos', 'cancel_sale', { sale: saleId });
export const returnPieces = (c: RpcClient, saleId: string, pieces: string[], reason?: string) =>
  call<ReturnResult>(c, 'pos', 'return_pieces', { sale: saleId, pieces, reason: reason || null });
/** Return whole bill lines (a brand piece, or all of an own item's quantity): stock back, credit note, cash refund. */
export const returnLines = (c: RpcClient, saleId: string, lineIds: string[], reason?: string) =>
  call<ReturnResult>(c, 'pos', 'return_lines', { sale: saleId, line_ids: lineIds, reason: reason || null });
/** Test gateway only (QA): play "customer paid" or "payment failed". Refused once the live gateway is on. */
export const testPaymentDecision = (c: RpcClient, paymentId: string, paid: boolean) =>
  call<void>(c, 'payments', 'test_decide', { payment: paymentId, paid });

export const POS_SWITCH = 'pos.sales';
export const PAY_LABEL: Record<PayMethod, string> = { cash: 'Cash', upi: 'UPI (QAPDA QR)', card: 'Card' };

export interface GatewaySetting { mode: 'mock' | 'razorpay' | 'off'; fee_bps: number }
/** QAPDA staff: which gateway takes UPI / card payments ('mock' = test stand-in for QA) and its fee. */
export const setGateway = (c: RpcClient, g: GatewaySetting) => call<void>(c, 'config', 'set_setting', { setting_key: 'payment_gateway', setting_value: g });
export const GATEWAY_LABEL: Record<GatewaySetting['mode'], string> = { off: 'Off — cash only', mock: 'Test gateway (no real money)', razorpay: 'Razorpay (live)' };
