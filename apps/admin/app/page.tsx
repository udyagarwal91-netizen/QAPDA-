import { ROLE_LABEL } from '@qapda/auth';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, staffSession } from '../lib/shell';

export const dynamic = 'force-dynamic';

export default async function Home() {
  const s = await staffSession('/');
  const role = s.state.memberships.find((m) => m.kind === 'qapda')?.role;
  return (
    <AdminShell s={s} active="/">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">QAPDA Admin</h1>
          <p className="mt-1 text-muted-foreground">Logged in as {role ? ROLE_LABEL[role] : 'staff'}, with your authenticator app.</p>
        </div>
        <Card>
          <CardHeader>
            <CardTitle>Today’s work</CardTitle>
            <CardDescription>Use the menu: approve brands and franchisees, approve MRPs, set refill margins and fee tiers.</CardDescription>
          </CardHeader>
          <CardContent className="flex flex-wrap gap-2 text-sm">
            <a className="underline" href="/approvals">Approvals</a> · <a className="underline" href="/mrp">MRP approvals</a> ·
            <a className="underline" href="/rates">Rate settings</a> · <a className="underline" href="/tiers">Fee tiers</a>
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
