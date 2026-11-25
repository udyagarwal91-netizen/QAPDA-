import { ADMIN_SWITCHES, type CompetitorRef } from '@qapda/catalog';
import { serverSupabase } from '@qapda/supabase/server';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff } from '../../lib/shell';
import { MrpProduct, type PendingSku } from './mrp-product';

export const dynamic = 'force-dynamic';

interface Product { id: string; org_id: string; name: string; base_code: string; category: string | null; competitor_refs: CompetitorRef[] }

export default async function MrpApprovals() {
  const s = await staffSession('/mrp');
  if (!(await screenOn(ADMIN_SWITCHES.mrpApprovals))) return <AdminShell s={s} active="/mrp"><SwitchedOff name="MRP approvals" /></AdminShell>;
  const sb = await serverSupabase();
  const { data: skus } = await sb.schema('catalog').from('skus')
    .select('id, product_id, code, colour, size, mrp_paise, brand_rate_paise, mrp_status, mrp_note')
    .eq('mrp_status', 'pending').order('code');
  const pending = (skus ?? []) as PendingSku[];
  const productIds = [...new Set(pending.map((x) => x.product_id))];
  const { data: products } = productIds.length
    ? await sb.schema('catalog').from('products').select('id, org_id, name, base_code, category, competitor_refs').in('id', productIds)
    : { data: [] };
  const orgIds = [...new Set(((products ?? []) as Product[]).map((p) => p.org_id))];
  const { data: orgs } = orgIds.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', orgIds) : { data: [] };
  const brandName = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  return (
    <AdminShell s={s} active="/mrp">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">MRP approvals</h1>
          <p className="mt-1 text-muted-foreground">
            QAPDA sets the MRP after the brand audit (PRD 14.1). Approve the brand’s MRP, set a different one, or reject with a note.
            The brand rate must stay at most half the MRP.
          </p>
        </div>
        {pending.length === 0 && (
          <Card><CardHeader><CardTitle>Nothing waiting</CardTitle><CardDescription>New and changed MRPs appear here.</CardDescription></CardHeader></Card>
        )}
        {((products ?? []) as Product[]).map((p) => (
          <MrpProduct key={p.id} brand={brandName.get(p.org_id) ?? 'Brand'} name={p.name} code={p.base_code} category={p.category}
            refs={p.competitor_refs ?? []} skus={pending.filter((x) => x.product_id === p.id)} />
        ))}
        {pending.length > 0 && (
          <Card><CardContent className="pt-5 text-sm text-muted-foreground">Every decision is written to the audit log with the old and new MRP.</CardContent></Card>
        )}
      </div>
    </AdminShell>
  );
}
