import { AppShell, Badge, Card, CardContent, CardDescription, CardHeader, CardTitle, type NavItem } from '@qapda/ui';
import { publicSupabaseEnv } from '@qapda/supabase';

// Screens from specs/brand-panel/SPEC.md.
const nav: NavItem[] = [
  { label: 'Home', href: '/' },
  { label: 'Register & KYC', href: '/register', comingIn: 'Step 2' },
  { label: 'Team', href: '/team', comingIn: 'Step 2' },
  { label: 'Products', href: '/products', comingIn: 'Step 4' },
  { label: 'Bulk upload', href: '/bulk', comingIn: 'Step 4' },
  { label: 'Stickers', href: '/stickers', comingIn: 'Later' },
  { label: 'Orders', href: '/orders', comingIn: 'Later' },
  { label: 'Packing station', href: '/packing', comingIn: 'Later' },
  { label: 'Consignment stock', href: '/stock', comingIn: 'Later' },
  { label: 'Settlements', href: '/settlements', comingIn: 'Later' },
];

export default function Home() {
  const connected = publicSupabaseEnv() !== null;
  return (
    <AppShell appName="Brand Panel" nav={nav}>
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">QAPDA Brand Panel</h1>
          <p className="mt-1 text-muted-foreground">For brands: list products, print stickers, pack orders and see settlements.</p>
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
              <li>Brand registration, KYC and team logins (step 2).</li>
              <li>Product listing in five tabs — Setup, Images, SKUs, Selling units, Buyer view (step 4).</li>
            </ol>
          </CardContent>
        </Card>
      </div>
    </AppShell>
  );
}
