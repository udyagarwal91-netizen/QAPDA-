import AsyncStorage from '@react-native-async-storage/async-storage';
import { myLoginState, type LoginState, type Membership } from '@qapda/auth';
import { feeState, type FeeState } from '@qapda/orders';
import { rpc, supabase } from './supabase';

export interface ShopSession { phone: string; state: LoginState; shop: Membership | null; fee: FeeState | null; appOn: boolean; feeOn: boolean; cartOn: boolean; receiveOn: boolean; posOn: boolean; ownOn: boolean; stockOn: boolean; auditOn: boolean; refillOn: boolean; returnsOn: boolean; settleOn: boolean; b2cOn: boolean; negotiationOn: boolean; offlineOn: boolean; hasOrder: boolean }

async function switchOn(key: string): Promise<boolean> {
  const { data, error } = await supabase.schema('config').rpc('switch_on', { switch_key: key });
  return !error && data === true;
}

/** Who is logged in, their shop (franchisee membership) and fee state. null = not logged in. */
export async function loadSession(): Promise<ShopSession | null> {
  const { data, error } = await supabase.auth.getUser();
  // No network: say so (the selling screen then works offline); a real "not logged in" returns null.
  if (error && !((error as { status?: number }).status ?? 0)) throw error;
  if (!data.user) return null;
  const state = await myLoginState(rpc());
  const shop = state.memberships.find((m) => m.kind === 'franchisee') ?? null;
  const [appOn, feeOn, cartOn, receiveOn, posOn, ownOn, stockOn, auditOn, refillOn, returnsOn, settleOn, b2cOn, negotiationOn, offlineOn] = await Promise.all([switchOn('store.app'), switchOn('franchise.fee_payment'), switchOn('orders.b2b_cart'), switchOn('inventory.receive_by_box'), switchOn('pos.sales'), switchOn('pos.own_products'), switchOn('inventory.stock_view'), switchOn('inventory.stock_audit'), switchOn('orders.refill'), switchOn('orders.returns'), switchOn('settle.statements'), switchOn('b2c.orders'), switchOn('orders.negotiation'), switchOn('pos.offline')]);
  const { count } = await supabase.schema('orders').from('b2b_orders').select('id', { count: 'exact', head: true }).neq('status', 'cancelled');
  const fee = shop && shop.status === 'approved' && shop.role === 'franchisee_owner' && state.has_mfa ? await feeState(rpc(), shop.org_id).catch(() => null) : null;
  return { phone: data.user.phone ?? '', state, shop, fee, appOn, feeOn, cartOn, receiveOn, posOn, ownOn, stockOn, auditOn, refillOn, returnsOn, settleOn, b2cOn, negotiationOn, offlineOn, hasOrder: (count ?? 0) > 0 };
}

const CACHE = 'qapda.session';
/** For the selling screen: the live session, or — with no network — the last one this phone saw (decision 0026). */
export async function loadSessionOrOffline(): Promise<{ s: ShopSession | null; offline: boolean }> {
  try {
    const s = await Promise.race([loadSession(), new Promise<never>((_, no) => setTimeout(() => no(new Error('timeout')), 8000))]);
    try { if (s) await AsyncStorage.setItem(CACHE, JSON.stringify(s)); else await AsyncStorage.removeItem(CACHE); } catch { /* storage blocked */ }
    return { s, offline: false };
  } catch {
    try { const c = await AsyncStorage.getItem(CACHE); return { s: c ? (JSON.parse(c) as ShopSession) : null, offline: true }; } catch { return { s: null, offline: true }; }
  }
}
export async function forgetSession() { try { await AsyncStorage.removeItem(CACHE); } catch { /* nothing to forget */ } }
