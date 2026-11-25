import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { CATALOG_SWITCHES } from '@qapda/catalog';
import { serverSupabase } from '@qapda/supabase/server';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../lib/shell';
import { BulkUpload } from './bulk-upload';

export const dynamic = 'force-dynamic';

export default async function Bulk() {
  const ctx = await brandContext('/bulk');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'bulk')) redirect('/');
  if (!(await screenOn(CATALOG_SWITCHES.bulkUpload))) return <BrandShell ctx={ctx} active="/bulk"><SwitchedOff name="Bulk upload" /></BrandShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('catalog').from('categories').select('name').order('sort');
  return (
    <BrandShell ctx={ctx} active="/bulk">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Bulk upload</h1>
          <p className="mt-1 text-muted-foreground">List many products at once: one row per SKU (colour × size), product details repeated on each row.</p>
        </div>
        {ctx.brand.status !== 'approved'
          ? <p className="text-sm text-muted-foreground">Listing opens after QAPDA approves your brand.</p>
          : <BulkUpload orgId={ctx.brand.org_id} categories={((data ?? []) as Array<{ name: string }>).map((c) => c.name)} />}
      </div>
    </BrandShell>
  );
}
