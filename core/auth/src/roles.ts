/**
 * Organisations, roles and what each role may do (PRD 14.2, 23; specs/auth; decision 0005).
 * The database enforces the same rules; these tables drive the screens.
 */
export type OrgKind = 'qapda' | 'brand' | 'franchisee' | 'rider';
export type Role =
  | 'qapda_admin' | 'qapda_ops'
  | 'brand_owner' | 'catalog_manager' | 'packing' | 'accounts' | 'returns_desk'
  | 'franchisee_owner' | 'cashier' | 'delivery_boy'
  | 'rider';

export const ROLES_BY_KIND: Record<OrgKind, Role[]> = {
  qapda: ['qapda_admin', 'qapda_ops'],
  brand: ['brand_owner', 'catalog_manager', 'packing', 'accounts', 'returns_desk'],
  franchisee: ['franchisee_owner', 'cashier', 'delivery_boy'],
  rider: ['rider'],
};

export const OWNER_ROLE: Record<Exclude<OrgKind, 'qapda'>, Role> = { brand: 'brand_owner', franchisee: 'franchisee_owner', rider: 'rider' };

/** Roles that must pass the authenticator app at every login (PRD 23, decision 0005). */
export const MFA_ROLES: ReadonlySet<Role> = new Set<Role>(['qapda_admin', 'qapda_ops', 'brand_owner', 'accounts', 'franchisee_owner']);

export const ROLE_LABEL: Record<Role, string> = {
  qapda_admin: 'QAPDA Admin', qapda_ops: 'QAPDA Ops',
  brand_owner: 'Brand Owner', catalog_manager: 'Catalog Manager', packing: 'Packing / Dispatch',
  accounts: 'Accounts', returns_desk: 'Returns Desk',
  franchisee_owner: 'Franchisee Owner', cashier: 'Cashier', delivery_boy: 'Delivery Boy',
  rider: 'QAPDA Rider',
};

export function needsMfa(roles: Iterable<Role>): boolean {
  for (const r of roles) if (MFA_ROLES.has(r)) return true;
  return false;
}

/** Roles an owner may invite. Owners are not created by invitation (QAPDA adds a second owner on request). */
export function invitableRoles(kind: Exclude<OrgKind, 'qapda'>): Role[] {
  return ROLES_BY_KIND[kind].filter((r) => r !== OWNER_ROLE[kind]);
}

/** Brand Panel screens per role (PRD 14.2, specs/brand-panel). */
export type BrandScreen =
  | 'home' | 'register' | 'team' | 'bank' | 'products' | 'bulk' | 'stickers' | 'orders' | 'packing'
  | 'stock' | 'settlements' | 'returns' | 'wallet' | 'sessions';

const ALL_BRAND: BrandScreen[] = ['home', 'register', 'team', 'bank', 'products', 'bulk', 'stickers', 'orders', 'packing', 'stock', 'settlements', 'returns', 'wallet', 'sessions'];
export const BRAND_SCREENS: Record<Exclude<Role, 'qapda_admin' | 'qapda_ops' | 'franchisee_owner' | 'cashier' | 'delivery_boy' | 'rider'>, BrandScreen[]> = {
  brand_owner: ALL_BRAND,
  catalog_manager: ['home', 'products', 'bulk', 'wallet', 'sessions'],
  packing: ['home', 'orders', 'packing', 'stickers', 'sessions'],
  accounts: ['home', 'settlements', 'wallet', 'stock', 'sessions'],
  returns_desk: ['home', 'returns', 'sessions'],
};

export function canSeeBrandScreen(roles: Iterable<Role>, screen: BrandScreen): boolean {
  for (const r of roles) if ((BRAND_SCREENS as Record<string, BrandScreen[]>)[r]?.includes(screen)) return true;
  return false;
}

/** Bank-detail changes: payouts go to the new account only after a 24-hour cooling period (PRD 23). */
export const BANK_COOLING_MS = 24 * 3600 * 1000;
export function bankActiveFrom(changedAt: string): string {
  return new Date(Date.parse(changedAt) + BANK_COOLING_MS).toISOString();
}

/** Second factor must be fresh (within 10 minutes) for money changes such as bank details. */
export const FRESH_MFA_MS = 10 * 60 * 1000;
export function mfaIsFresh(amr: Array<{ method: string; timestamp: number }> | undefined, now: number): boolean {
  return !!amr?.some((a) => a.method === 'totp' && now - a.timestamp * 1000 <= FRESH_MFA_MS);
}

/** Idle logout (decision 0005 proposed default): web 12 hours, Store OS 30 days. */
export const IDLE_LOGOUT_MS = { web: 12 * 3600 * 1000, storeOs: 30 * 24 * 3600 * 1000 } as const;
