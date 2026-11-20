import { AppShell, Badge, Card, CardContent, CardDescription, CardHeader, CardTitle, type NavItem } from '@qapda/ui';
import { publicSupabaseEnv } from '@qapda/supabase';

// Screens from specs/admin/SPEC.md, in build order.
const nav: NavItem[] = [
  { label: 'Home', href: '/' },
  { label: 'Approvals', href: '/approvals', comingIn: 'Step 3' },
  { label: 'MRP approvals', href: '/mrp', comingIn: 'Step 3' },
  { label: 'Rate settings', href: '/rates', comingIn: 'Step 3' },
  { label: 'Tiers', href: '/tiers', comingIn: 'Step 3' },
  { label: 'Orders & discrepancies', href: '/orders', comingIn: 'Later' },
  { label: 'Stock age', href: '/stock-age', comingIn: 'Later' },
  { label: 'Settlement runs', href: '/settlements', comingIn: 'Later' },
  { label: 'Audit log', href: '/audit', comingIn: 'Later' },
];

export default function Home() {
  const connected = publicSupabaseEnv() !== null;
  return (
    <AppShell appName="Admin" nav={nav}>
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">QAPDA Admin</h1>
          <p className="mt-1 text-muted-foreground">For QAPDA staff: approvals, prices, tiers, settlements and the audit log.</p>
        </div>
        <Card>
          <CardHeader>
            <div className="flex items-center justify-between gap-3">
              <CardTitle>Database connection</CardTitle>
              {connected ? <Badge tone="success">Set up</Badge> : <Badge tone="warning">Not set up yet</Badge>}
            </div>
            <CardDescription>
              {connected
                ? 'This app knows which Supabase project to use. Login arrives in step 2.'
                : 'Param adds SUPABASE_URL and SUPABASE_ANON_KEY in Vercel for this app. Nothing else is needed here.'}
            </CardDescription>
          </CardHeader>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle>What comes next</CardTitle>
          </CardHeader>
          <CardContent>
            <ol className="list-decimal space-y-1 pl-5 text-sm">
              <li>Login by phone OTP, with authenticator 2FA for QAPDA staff (step 2).</li>
              <li>Approvals queue, MRP approvals, rate settings and tiers (step 3).</li>
            </ol>
          </CardContent>
        </Card>
      </div>
    </AppShell>
  );
}
