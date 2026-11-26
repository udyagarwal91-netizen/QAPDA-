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
  order_lines: Array<{ id: string; sku_id: string; label: string; price_paise: Paise; piece_serial: string | null }> }
export type OrderStatus = 'awaiting_payment' | 'placed' | 'accepted' | 'packed' | 'ready_for_pickup' | 'out_for_delivery' | 'delivered' | 'completed' | 'cancelled';
export interface Job { order: string; shop: string; shop_distance_m: number; trip_m: number | null; items: number; earning_paise: Paise }

export const nearby = (c: RpcClient, lat: number, lng: number) => call<NearbyProduct[]>(c, 'nearby', { lat, lng });
export const placeOrder = (c: RpcClient, lines: Array<{ sku_id: string; qty: number }>, address: string, lat: number, lng: number, method: 'upi' | 'card') =>
  call<{ order: string; items_paise: Paise; delivery_fee_paise: Paise; total_paise: Paise; payment: { id: string; test_mode: boolean } }>(c, 'place_order', { lines, address, lat, lng, pay_method: method });
export const cancelOrder = (c: RpcClient, orderId: string, reason: string) => call<void>(c, 'cancel', { ord: orderId, reason });
export const setShop = (c: RpcClient, shopId: string, s: { lat: number; lng: number; pincode: string; online: boolean; own_delivery: boolean; radius_m?: number }) =>
  call<void>(c, 'set_shop', { shop: shopId, lat: s.lat, lng: s.lng, pincode: s.pincode, online: s.online, own_delivery: s.own_delivery, radius_m: s.radius_m ?? 5000 });
export const acceptOrder = (c: RpcClient, orderId: string) => call<void>(c, 'accept', { ord: orderId });
export const pickOrder = (c: RpcClient, orderId: string, serials: string[]) => call<void>(c, 'pick', { ord: orderId, serials });
export const handover = (c: RpcClient, orderId: string, by: 'own' | 'qapda') => call<void>(c, 'handover', { ord: orderId, by_whom: by });
export const deliver = (c: RpcClient, orderId: string, code: string) => call<void>(c, 'deliver', { ord: orderId, code });
export const riderJobs = (c: RpcClient, riderOrg: string, lat: number, lng: number) => call<Job[]>(c, 'rider_jobs', { rider: riderOrg, lat, lng });
export const riderAccept = (c: RpcClient, riderOrg: string, orderId: string) => call<{ shop: string; shop_address: string | null; drop_address: string }>(c, 'rider_accept', { rider: riderOrg, ord: orderId });
export const riderPickup = (c: RpcClient, riderOrg: string, orderId: string, serials: string[]) => call<void>(c, 'rider_pickup', { rider: riderOrg, ord: orderId, serials });
export const riderEarnings = (c: RpcClient, riderOrg: string) => call<{ balance_paise: Paise; deliveries: number }>(c, 'rider_earnings', { rider: riderOrg });
export const addRider = (c: RpcClient, name: string, phone: string) => call<string>(c, 'add_rider', { rider_name: name, phone });
export const settleDue = (c: RpcClient) => call<number>(c, 'settle_due', {});

export const STATUS_LABEL: Record<OrderStatus, string> = {
  awaiting_payment: 'Waiting for payment', placed: 'Order placed — waiting for the shop', accepted: 'Shop is getting it ready', packed: 'Packed',
  ready_for_pickup: 'Waiting for the delivery partner', out_for_delivery: 'On the way', delivered: 'Delivered', completed: 'Delivered', cancelled: 'Cancelled',
};
export const B2C_SWITCH = 'b2c.orders';
/** A city centre for testing without GPS (Bengaluru MG Road). Maps / address search plug in later. */
export const TEST_LOCATION = { lat: 12.9756, lng: 77.6066, label: 'Test location — MG Road, Bengaluru' };
export const km = (m: number | null | undefined) => (m == null ? '' : m < 1000 ? `${m} m` : `${(m / 1000).toFixed(1)} km`);
