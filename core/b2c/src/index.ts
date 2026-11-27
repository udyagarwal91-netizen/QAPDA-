// Public interface of core/b2c. Apps and other modules import only from here.
import type { RpcClient } from '../../auth/src/index';
import type { Paise } from '../../ledger/src/index';

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('b2c').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}

export interface NearbySku { sku_id: string; colour: string | null; size: string; price_paise: Paise; mrp_paise: Paise; in_stock: number }
export interface NearbyProduct { product_id: string; name: string; brand: string; category: string | null; image: string | null; skus: NearbySku[]; in_stock: boolean }
export interface CustomerOrder { id: string; status: OrderStatus; items_paise: Paise; delivery_fee_paise: Paise; total_paise: Paise; address: string; otp: string;
  delivery_by: 'own' | 'qapda' | null; created_at: string; delivered_at: string | null; shop_id: string; customer_phone: string | null; distance_m: number | null;
  invoice_no?: string | null; seller?: { name: string; trade_name: string; gstin: string | null; address: string | null; state_code: string | null } | null; returned_paise?: Paise;
  order_lines: Array<{ id: string; sku_id: string | null; own_item_id?: string | null; label: string; price_paise: Paise; piece_serial: string | null; hsn?: string | null; gst_bps?: number | null;
    taxable_paise?: Paise | null; cgst_paise?: Paise | null; sgst_paise?: Paise | null; returned?: 'at_door' | 'after_delivery' | null }> }
export type OrderStatus = 'awaiting_payment' | 'placed' | 'accepted' | 'packed' | 'ready_for_pickup' | 'out_for_delivery' | 'delivered' | 'completed' | 'cancelled' | 'returned';
export interface Job { order: string; shop: string; shop_distance_m: number; trip_m: number | null; items: number; earning_paise: Paise }

export const nearby = (c: RpcClient, lat: number, lng: number) => call<NearbyProduct[]>(c, 'nearby', { lat, lng });
export const placeOrder = (c: RpcClient, lines: Array<{ sku_id: string; qty: number } | { own_item_id: string; qty: number }>, address: string, lat: number, lng: number, method: 'upi' | 'card') =>
  call<{ order: string; items_paise: Paise; delivery_fee_paise: Paise; total_paise: Paise; payment: { id: string; test_mode: boolean } }>(c, 'place_order', { lines, address, lat, lng, pay_method: method });
export const cancelOrder = (c: RpcClient, orderId: string, reason: string) => call<void>(c, 'cancel', { ord: orderId, reason });
export const setShop = (c: RpcClient, shopId: string, s: { lat: number; lng: number; pincode: string; online: boolean; own_delivery: boolean; radius_m?: number }) =>
  call<void>(c, 'set_shop', { shop: shopId, lat: s.lat, lng: s.lng, pincode: s.pincode, online: s.online, own_delivery: s.own_delivery, radius_m: s.radius_m ?? 5000 });
export const acceptOrder = (c: RpcClient, orderId: string) => call<void>(c, 'accept', { ord: orderId });
export const pickOrder = (c: RpcClient, orderId: string, serials: string[]) => call<void>(c, 'pick', { ord: orderId, serials });
export const handover = (c: RpcClient, orderId: string, by: 'own' | 'qapda') => call<void>(c, 'handover', { ord: orderId, by_whom: by });
export const deliver = (c: RpcClient, orderId: string, code: string, doorReturns: string[] = []) =>
  call<{ invoice_no: string | null; refund_paise: Paise; returned_at_door: number }>(c, 'deliver', { ord: orderId, code, door_returns: doorReturns });
export interface CustomerReturn { id: string; order_id: string; shop_id: string; line_ids: string[]; reason: string; status: 'requested' | 'approved' | 'rejected' | 'picked_up' | 'received';
  pickup_by: 'own' | 'qapda' | null; rider_org: string | null; refund_paise: Paise; cost_paise: Paise; credit_note_no: string | null; note: string | null; created_at: string }
export interface ReturnJob { return: string; address: string; items: number; shop: string; earning_paise: Paise; mine: boolean }
export const requestReturn = (c: RpcClient, orderId: string, lineIds: string[], reason: string) => call<string>(c, 'request_return', { ord: orderId, lines: lineIds, reason });
export const decideReturn = (c: RpcClient, returnId: string, approve: boolean, reason?: string) => call<void>(c, 'decide_return', { ret: returnId, approve, reason_text: reason ?? null });
export const riderReturnJobs = (c: RpcClient, riderOrg: string) => call<ReturnJob[]>(c, 'rider_return_jobs', { rider: riderOrg });
export const returnPickup = (c: RpcClient, returnId: string, riderOrg: string | null, serials: string[]) => call<void>(c, 'return_pickup', { ret: returnId, rider: riderOrg, serials });
export const returnReceived = (c: RpcClient, returnId: string, serials: string[]) =>
  call<{ refund_paise: Paise; pickup_cost_paise: Paise; credit_note_no: string | null }>(c, 'return_received', { ret: returnId, serials });
export const RETURN_STATUS: Record<CustomerReturn['status'], string> = { requested: 'Return requested — QAPDA is checking', approved: 'Return approved — pickup coming',
  rejected: 'Return not accepted', picked_up: 'Picked up — refund after the shop checks it', received: 'Refunded' };
export const riderJobs = (c: RpcClient, riderOrg: string, lat: number, lng: number) => call<Job[]>(c, 'rider_jobs', { rider: riderOrg, lat, lng });
export const riderAccept = (c: RpcClient, riderOrg: string, orderId: string) => call<{ shop: string; shop_address: string | null; drop_address: string }>(c, 'rider_accept', { rider: riderOrg, ord: orderId });
export const riderPickup = (c: RpcClient, riderOrg: string, orderId: string, serials: string[]) => call<void>(c, 'rider_pickup', { rider: riderOrg, ord: orderId, serials });
export const riderEarnings = (c: RpcClient, riderOrg: string) => call<{ balance_paise: Paise; deliveries: number }>(c, 'rider_earnings', { rider: riderOrg });
export const addRider = (c: RpcClient, name: string, phone: string) => call<string>(c, 'add_rider', { rider_name: name, phone });
export const settleDue = (c: RpcClient) => call<number>(c, 'settle_due', {});

export const STATUS_LABEL: Record<OrderStatus, string> = {
  awaiting_payment: 'Waiting for payment', placed: 'Order placed — waiting for the shop', accepted: 'Shop is getting it ready', packed: 'Packed',
  ready_for_pickup: 'Waiting for the delivery partner', out_for_delivery: 'On the way', delivered: 'Delivered', completed: 'Delivered', cancelled: 'Cancelled', returned: 'Returned',
};
export const B2C_SWITCH = 'b2c.orders';
/** A city centre for testing without GPS (Bengaluru MG Road). Maps / address search plug in later. */
export const TEST_LOCATION = { lat: 12.9756, lng: 77.6066, label: 'Test location — MG Road, Bengaluru' };
export const km = (m: number | null | undefined) => (m == null ? '' : m < 1000 ? `${m} m` : `${(m / 1000).toFixed(1)} km`);

// Shop's own products online (migration 0027).
export interface NearbyOwn { own_item_id: string; shop: string; shop_id: string; name: string; colour: string | null; size: string | null; price_paise: Paise; mrp_paise: Paise | null; in_stock: number }
export const nearbyOwn = (c: RpcClient, lat: number, lng: number) => call<NearbyOwn[]>(c, 'nearby_own', { lat, lng });
export async function requestOwnOnline(c: RpcClient, shopId: string, itemId: string, online: boolean): Promise<string> {
  const { data, error } = await c.schema('catalog').rpc('request_own_online', { shop: shopId, item: itemId, on_line: online });
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as string;
}
export async function decideOwnOnline(c: RpcClient, itemId: string, approve: boolean, reason?: string): Promise<void> {
  const { error } = await c.schema('catalog').rpc('decide_own_online', { item: itemId, approve, reason_text: reason ?? null });
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
}
export const ONLINE_STATUS: Record<string, string> = { off: 'Not online', requested: 'Waiting for QAPDA approval', approved: 'Online', rejected: 'Not approved', paused: 'Paused by QAPDA' };

// Acceptance timer and re-routing (PRD 19.6, decision 0025).
export const ACCEPT_MINUTES = 5;
/** Seconds left for the shop to accept, from when the order was offered to it (never below 0). */
export function acceptSecondsLeft(o: { offered_at?: string | null; paid_at?: string | null; created_at: string }, now = Date.now(), minutes = ACCEPT_MINUTES): number {
  const from = Date.parse(o.offered_at ?? o.paid_at ?? o.created_at);
  return Math.max(0, Math.round((from + minutes * 60_000 - now) / 1000));
}
export const declineOrder = (c: RpcClient, orderId: string, reason: string) => call<'moved' | 'cancelled'>(c, 'decline', { ord: orderId, reason });
export interface Acceptance { shop_id: string; shop: string; offered: number; accepted: number; timeout: number; declined: number; rate_pct: number | null }
export const acceptance = (c: RpcClient, days = 30) => call<Acceptance[] | null>(c, 'acceptance', { days });
export const addReturnPhotos = (c: RpcClient, returnId: string, paths: string[]) => call<void>(c, 'add_return_photos', { ret: returnId, paths });
/** Storage path for a return photo: <customer>/<return>/<n>.<ext> (the bucket's rules check this). */
export function returnPhotoPath(customerId: string, returnId: string, n: number, fileName: string): string {
  const ext = (fileName.split('.').pop() ?? 'jpg').toLowerCase().replace(/[^a-z]/g, '').slice(0, 4) || 'jpg';
  return `${customerId}/${returnId}/photo-${n}.${ext === 'jpeg' ? 'jpg' : ext}`;
}

// Customer feedback and the own-goods quality watch (PRD 19.4; decision 0030).
export const rateOrder = (c: RpcClient, orderId: string, rating: number, comment: string, complaintLines: string[] = []) =>
  call<void>(c, 'rate_order', { ord: orderId, rating, comment, complaint_lines: complaintLines });
export interface OwnQuality { own_item_id: string; label: string; shop: string; shop_id: string; orders: number; avg_rating: number | null; complaints: number; last_complaint: string | null; online_status: string }
export const ownQuality = (c: RpcClient, days = 90) => call<OwnQuality[] | null>(c, 'own_quality', { days });

// The customer may pick a specific nearby store (PRD 19.6; decision 0032).
export interface NearbyShop { shop_id: string; name: string; distance_m: number; pieces: number }
export const nearbyShops = (c: RpcClient, lat: number, lng: number) => call<NearbyShop[]>(c, 'nearby_shops', { lat, lng });
export const placeOrderAt = (c: RpcClient, shopId: string, lines: Array<{ sku_id: string; qty: number } | { own_item_id: string; qty: number }>, address: string, lat: number, lng: number, method: 'upi' | 'card') =>
  call<{ order: string; items_paise: Paise; delivery_fee_paise: Paise; total_paise: Paise; payment: { id: string; test_mode: boolean } }>(c, 'place_order_at', { shop: shopId, lines, address, lat, lng, pay_method: method });
