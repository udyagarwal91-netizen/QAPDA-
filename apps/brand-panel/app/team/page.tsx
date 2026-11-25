import { redirect } from 'next/navigation';
import { BrandShell, brandContext } from '../../lib/shell';
import { TeamPanel } from './team-panel';

export const dynamic = 'force-dynamic';

export default async function Team() {
  const ctx = await brandContext('/team');
  if (!ctx.brand || ctx.brand.role !== 'brand_owner') redirect('/');
  return (
    <BrandShell ctx={ctx} active="/team">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Team</h1>
          <p className="mt-1 text-muted-foreground">Everyone logs in with their own phone. No shared logins.</p>
        </div>
        <TeamPanel orgId={ctx.brand.org_id} myId={ctx.userId} />
      </div>
    </BrandShell>
  );
}
