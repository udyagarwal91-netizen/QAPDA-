import { redirect } from 'next/navigation';
import { BrandShell, brandContext } from '../../lib/shell';
import { BankPanel } from './bank-panel';

export const dynamic = 'force-dynamic';

export default async function Bank() {
  const ctx = await brandContext('/bank');
  if (!ctx.brand || ctx.brand.role !== 'brand_owner') redirect('/');
  return (
    <BrandShell ctx={ctx} active="/bank">
      <div className="flex max-w-2xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Bank details</h1>
          <p className="mt-1 text-muted-foreground">Where QAPDA pays your brand. A new account starts receiving payouts 24 hours after you add it.</p>
        </div>
        <BankPanel orgId={ctx.brand.org_id} />
      </div>
    </BrandShell>
  );
}
