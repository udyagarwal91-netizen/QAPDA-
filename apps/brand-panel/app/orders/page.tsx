import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { formatINR } from '@qapda/ledger';
import { ORDER_SWITCHES } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../lib/shell';

export const dynamic = 'force-dynamic';

interface Sub { id: string; status: string; total_mrp_paise: number; total_brand_paise: number; pieces: number; created_at: string }
export const ORDER_STATUS: Record<string, { label: string; tone: 'warning' | 'info' | 'success' | 'neutral' | 'danger' }> = {
  placed: { label: 'To pack', tone: 'warning' }, packing: { label: 'Packing', tone: 'info' }, dispatched: { label: 'Dispatched', tone: 'success' },
  received: { label: 'Received', tone: 'success' }, cancelled: { label: 'Cancelled', tone: 'danger' },
};

export default async function Orders() {
  const ctx = await brandContext('/orders');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'orders')) redirect('/');
  if (!(await screenOn(ORDER_SWITCHES.cart))) return <BrandShell ctx={ctx} active="/orders"><SwitchedOff name="Orders" /></BrandShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('orders').from('sub_orders').select('id, status, total_mrp_paise, total_brand_paise, pieces, created_at')
    .eq('org_id', ctx.brand.org_id).order('created_at', { ascending: true });
  const subs = (data ?? []) as Sub[];
  const shipTo = await Promise.all(subs.map(async (s) => ((await sb.schema('orders').rpc('ship_to', { sub: s.id })).data as { name: string } | null)?.name ?? 'Shop'));
  const open = subs.map((s, i) => ({ ...s, shop: shipTo[i]! })).filter((s) => s.status === 'placed' || s.status === 'packing');
  const done = subs.map((s, i) => ({ ...s, shop: shipTo[i]! })).filter((s) => !(s.status === 'placed' || s.status === 'packing')).reverse();
  const Row = ({ s }: { s: (typeof open)[number] }) => (
    <li><a href={`/orders/${s.id}`} className="flex flex-wrap items-center justify-between gap-2 px-3 py-3 text-sm hover:bg-muted">
      <span className="font-medium">{s.shop} <span className="font-normal text-muted-foreground">· {new Date(s.created_at).toLocaleDateString('en-IN', { dateStyle: 'medium' })}</span></span>
      <span className="flex items-center gap-2">{s.pieces} pcs · {formatINR(s.total_brand_paise)} at your rate <Badge tone={ORDER_STATUS[s.status]?.tone ?? 'neutral'}>{ORDER_STATUS[s.status]?.label ?? s.status}</Badge></span>
    </a></li>
  );
  return (
    <BrandShell ctx={ctx} active="/orders">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Orders</h1>
          <p className="mt-1 text-muted-foreground">Orders from QAPDA franchisees, oldest first. Open one to see exactly what goes in each box.</p>
        </div>
        <Card>
          <CardHeader><CardTitle>{open.length ? `${open.length} to pack` : 'Nothing to pack'}</CardTitle><CardDescription>Stock for these orders is already set aside from your SKU stock.</CardDescription></CardHeader>
          {open.length > 0 && <CardContent><ul className="divide-y divide-border rounded-md border border-border">{open.map((s) => <Row key={s.id} s={s} />)}</ul></CardContent>}
        </Card>
        {done.length > 0 && <Card><CardHeader><CardTitle>Earlier</CardTitle></CardHeader><CardContent><ul className="divide-y divide-border rounded-md border border-border">{done.map((s) => <Row key={s.id} s={s} />)}</ul></CardContent></Card>}
      </div>
    </BrandShell>
  );
}
