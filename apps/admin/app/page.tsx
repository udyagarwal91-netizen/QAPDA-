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
            <CardTitle>What comes next</CardTitle>
            <CardDescription>Step 3 adds the screens; the rules behind them are already in the database.</CardDescription>
          </CardHeader>
          <CardContent>
            <ol className="list-decimal space-y-1 pl-5 text-sm">
              <li>Approvals queue: brands and franchisees waiting for KYC approval (QAPDA Admin or Ops approve).</li>
              <li>MRP approvals, rate settings and tiers.</li>
            </ol>
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
