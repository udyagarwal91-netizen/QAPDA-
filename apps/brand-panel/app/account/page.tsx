import { SessionsPanel } from '@qapda/auth-ui';
import { BrandShell, brandContext } from '../../lib/shell';

export const dynamic = 'force-dynamic';

export default async function Account() {
  const ctx = await brandContext('/account');
  return (
    <BrandShell ctx={ctx} active="/account">
      <div className="flex max-w-2xl flex-col gap-6">
        <h1 className="text-2xl font-semibold">My account</h1>
        <SessionsPanel />
      </div>
    </BrandShell>
  );
}
