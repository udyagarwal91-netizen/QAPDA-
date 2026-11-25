import { myLoginState, type LoginState, type Membership } from '@qapda/auth';
import { feeState, type FeeState } from '@qapda/orders';
import { rpc, supabase } from './supabase';

export interface ShopSession { phone: string; state: LoginState; shop: Membership | null; fee: FeeState | null; appOn: boolean; feeOn: boolean }

async function switchOn(key: string): Promise<boolean> {
  const { data, error } = await supabase.schema('config').rpc('switch_on', { switch_key: key });
  return !error && data === true;
}

/** Who is logged in, their shop (franchisee membership) and fee state. null = not logged in. */
export async function loadSession(): Promise<ShopSession | null> {
  const { data } = await supabase.auth.getUser();
  if (!data.user) return null;
  const state = await myLoginState(rpc());
  const shop = state.memberships.find((m) => m.kind === 'franchisee') ?? null;
  const [appOn, feeOn] = await Promise.all([switchOn('store.app'), switchOn('franchise.fee_payment')]);
  const fee = shop && shop.status === 'approved' && shop.role === 'franchisee_owner' && state.has_mfa ? await feeState(rpc(), shop.org_id).catch(() => null) : null;
  return { phone: data.user.phone ?? '', state, shop, fee, appOn, feeOn };
}
