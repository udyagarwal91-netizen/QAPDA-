import { formatINR } from '@qapda/ledger';
import { ORDER_SWITCHES } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../lib/shell';
import { CancelPart } from './cancel-part';

export const dynamic = 'force-dynamic';

interface Order { id: string; org_id: string; kind: string; status: string; total_mrp_paise: number; limit_paise: number; placed_at: string; cancel_reason: string | null;
  sub_orders: Array<{ id: string; org_id: string; status: string; pieces: number; total_mrp_paise: number; cancel_reason: string | null }> }
const TONE: Record<string, 'warning' | 'info' | 'success' | 'danger' | 'neutral'> = { placed: 'warning', packing: 'info', dispatched: 'success', received: 'success', cancelled: 'danger', closed: 'neutral' };

export default async function Orders() {
  const s = await staffSession('/orders');
  if (!(await screenOn(ORDER_SWITCHES.cart))) return <AdminShell s={s} active="/orders"><SwitchedOff name="Orders" /></AdminShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('orders').from('b2b_orders')
    .select('id, org_id, kind, status, total_mrp_paise, limit_paise, placed_at, cancel_reason, sub_orders(id, org_id, status, pieces, total_mrp_paise, cancel_reason)')
    .order('placed_at', { ascending: false }).limit(100);
  const orders = (data ?? []) as Order[];
  const ids = [...new Set(orders.flatMap((o) => [o.org_id, ...o.sub_orders.map((x) => x.org_id)]))];
  const { data: orgs } = ids.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', ids) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  return (
    <AdminShell s={s} active="/orders">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Orders</h1>
          <p className="mt-1 text-muted-foreground">All B2B orders, newest first. Each order is split by brand. QAPDA can cancel a brand’s part until it is dispatched; its stock goes back to the brand.</p>
        </div>
        {orders.length === 0 && <Card><CardHeader><CardTitle>No orders yet</CardTitle></CardHeader></Card>}
        {orders.map((o) => (
          <Card key={o.id}>
            <CardHeader>
              <CardTitle className="flex flex-wrap items-center gap-2">{name.get(o.org_id) ?? 'Shop'} <Badge tone={TONE[o.status]}>{o.status}</Badge> <Badge>{o.kind === 'first' ? 'First order' : o.kind}</Badge></CardTitle>
              <CardDescription>{when(o.placed_at)} · {formatINR(o.total_mrp_paise)} at MRP · limit {formatINR(o.limit_paise)} ({Math.round((o.total_mrp_paise / o.limit_paise) * 100)}%){o.cancel_reason ? ` · cancelled: ${o.cancel_reason}` : ''}</CardDescription>
            </CardHeader>
            <CardContent>
              <ul className="divide-y divide-border rounded-md border border-border">
                {o.sub_orders.map((x) => (
                  <li key={x.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                    <span>{name.get(x.org_id) ?? 'Brand'} · {x.pieces} pcs · {formatINR(x.total_mrp_paise)}{x.cancel_reason ? ` · ${x.cancel_reason}` : ''}</span>
                    <span className="flex items-center gap-2"><Badge tone={TONE[x.status]}>{x.status}</Badge>{(x.status === 'placed' || x.status === 'packing') && <CancelPart subId={x.id} />}</span>
                  </li>
                ))}
              </ul>
            </CardContent>
          </Card>
        ))}
      </div>
    </AdminShell>
  );
}
