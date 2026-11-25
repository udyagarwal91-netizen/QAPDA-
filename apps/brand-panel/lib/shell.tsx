import type { ReactNode } from 'react';
import { canSeeBrandScreen, ROLE_LABEL, type BrandScreen, type Membership } from '@qapda/auth';
import { IdleLogout, LogoutButton } from '@qapda/auth-ui';
import { requireSession, type Session } from '@qapda/auth-ui/server';
import { AppShell, type NavItem } from '@qapda/ui';

const SCREENS: Array<{ screen: BrandScreen; label: string; href: string; comingIn?: string }> = [
  { screen: 'home', label: 'Home', href: '/' },
  { screen: 'team', label: 'Team', href: '/team' },
  { screen: 'bank', label: 'Bank details', href: '/bank' },
  { screen: 'products', label: 'Products', href: '/products', comingIn: 'Step 4' },
  { screen: 'bulk', label: 'Bulk upload', href: '/bulk', comingIn: 'Step 4' },
  { screen: 'stickers', label: 'Stickers', href: '/stickers', comingIn: 'Later' },
  { screen: 'orders', label: 'Orders', href: '/orders', comingIn: 'Later' },
  { screen: 'packing', label: 'Packing station', href: '/packing', comingIn: 'Later' },
  { screen: 'stock', label: 'Consignment stock', href: '/stock', comingIn: 'Later' },
  { screen: 'settlements', label: 'Settlements', href: '/settlements', comingIn: 'Later' },
  { screen: 'returns', label: 'Returns', href: '/returns', comingIn: 'Later' },
  { screen: 'sessions', label: 'My account', href: '/account' },
];

export interface BrandContext extends Session {
  /** The brand this user works in (first brand membership; choosing between several comes later). */
  brand: Membership | null;
}

export async function brandContext(path: string): Promise<BrandContext> {
  const session = await requireSession(path);
  const brand = session.state.memberships.find((m) => m.kind === 'brand') ?? null;
  return { ...session, brand };
}

export function BrandShell({ ctx, active, children }: { ctx: BrandContext; active: string; children: ReactNode }) {
  const roles = ctx.state.memberships.filter((m) => m.kind === 'brand').map((m) => m.role);
  const nav: NavItem[] = roles.length
    ? SCREENS.filter((s) => canSeeBrandScreen(roles, s.screen)).map(({ label, href, comingIn }) => ({ label, href, ...(comingIn ? { comingIn } : {}) }))
    : [{ label: 'Home', href: '/' }, { label: 'Register your brand', href: '/register' }, { label: 'My account', href: '/account' }];
  const who = `+${ctx.phone.slice(0, 2)} ${ctx.phone.slice(2)}${ctx.brand ? ` · ${ROLE_LABEL[ctx.brand.role]}` : ''}`;
  return (
    <AppShell appName="Brand Panel" nav={nav} activeHref={active}
      headerRight={<><span className="hidden text-muted-foreground sm:inline">{who}</span><LogoutButton /></>}>
      <IdleLogout />
      {children}
    </AppShell>
  );
}
