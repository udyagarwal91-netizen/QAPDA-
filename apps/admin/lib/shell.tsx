import type { ReactNode } from 'react';
import { ROLE_LABEL } from '@qapda/auth';
import { IdleLogout, LogoutButton } from '@qapda/auth-ui';
import { requireSession, type Session } from '@qapda/auth-ui/server';
import { switchOn } from '@qapda/supabase';
import { serverSupabase } from '@qapda/supabase/server';
import { AppShell, Card, CardDescription, CardHeader, CardTitle, type NavItem } from '@qapda/ui';

// Screens from specs/admin/SPEC.md, in build order.
const NAV: NavItem[] = [
  { label: 'Home', href: '/' },
  { label: 'Approvals', href: '/approvals' },
  { label: 'MRP approvals', href: '/mrp' },
  { label: 'Rate settings', href: '/rates' },
  { label: 'Prices & territories', href: '/pricing' },
  { label: 'Fee tiers', href: '/tiers' },
  { label: 'Fee payments', href: '/fees' },
  { label: 'Orders & discrepancies', href: '/orders' },
  { label: 'Payments', href: '/payments' },
  { label: 'Offline bills', href: '/offline-bills' },
  { label: 'Reconciliation', href: '/reconciliation' },
  { label: 'Wallet, AI & WhatsApp', href: '/engage' },
  { label: 'Riders & online orders', href: '/riders' },
  { label: 'Stock age', href: '/stock-age' },
  { label: 'Settlement runs', href: '/settlements' },
  { label: 'Audit log', href: '/audit' },
  { label: 'My account', href: '/account' },
];

export async function staffSession(path: string): Promise<Session & { staff: boolean }> {
  const s = await requireSession(path);
  return { ...s, staff: s.roles.some((r) => r === 'qapda_admin' || r === 'qapda_ops') };
}

export function AdminShell({ s, active, children }: { s: Session & { staff: boolean }; active: string; children: ReactNode }) {
  const role = s.state.memberships.find((m) => m.kind === 'qapda')?.role;
  return (
    <AppShell appName="Admin" nav={s.staff ? NAV : [{ label: 'My account', href: '/account' }]} activeHref={active}
      headerRight={<><span className="hidden text-muted-foreground sm:inline">+{s.phone.slice(0, 2)} {s.phone.slice(2)}{role ? ` · ${ROLE_LABEL[role]}` : ''}</span><LogoutButton /></>}>
      <IdleLogout />
      {s.staff ? children : (
        <Card>
          <CardHeader>
            <CardTitle>This app is for QAPDA staff</CardTitle>
            <CardDescription>Your number is not a QAPDA staff login. Brands use the Brand Panel.</CardDescription>
          </CardHeader>
        </Card>
      )}
    </AppShell>
  );
}

/** Feature switch check for a screen (CLAUDE.md rule 7). */
export async function screenOn(key: string): Promise<boolean> {
  return switchOn(await serverSupabase(), key);
}

export function SwitchedOff({ name }: { name: string }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle>{name} is switched off</CardTitle>
        <CardDescription>This screen is ready but not turned on yet. QAPDA turns it on in the feature switches.</CardDescription>
      </CardHeader>
    </Card>
  );
}

export const when = (iso: string | null | undefined) =>
  iso ? new Date(iso).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Kolkata' }) : '—';
