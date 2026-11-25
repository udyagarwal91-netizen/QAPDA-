import { SessionsPanel } from '@qapda/auth-ui';
import { AdminShell, staffSession } from '../../lib/shell';

export const dynamic = 'force-dynamic';

export default async function Account() {
  const s = await staffSession('/account');
  return (
    <AdminShell s={{ ...s, staff: true }} active="/account">
      <div className="flex max-w-2xl flex-col gap-6">
        <h1 className="text-2xl font-semibold">My account</h1>
        <SessionsPanel />
      </div>
    </AdminShell>
  );
}
