import { formatINR } from '@qapda/ledger';
import { ORDER_SWITCHES, PROBLEM_LABEL } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../lib/shell';
import { CancelPart } from './cancel-part';
import { DecideProblem } from './decide';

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
  const { data: probData } = await sb.schema('orders').from('discrepancies')
    .select('id, kind, org_id, franchisee_id, reported_by_org, box_serials, pieces, note, raised_at').eq('status', 'open').order('raised_at');
  const problems = (probData ?? []) as Array<{ id: string; kind: string; org_id: string; franchisee_id: string; reported_by_org: string; box_serials: string[]; pieces: string[]; note: string | null; raised_at: string }>;
  const ids = [...new Set([...orders.flatMap((o) => [o.org_id, ...o.sub_orders.map((x) => x.org_id)]), ...problems.flatMap((p) => [p.org_id, p.franchisee_id, p.reported_by_org])])];
  const { data: orgs } = ids.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', ids) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  return (
    <AdminShell s={s} active="/orders">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Orders</h1>
          <p className="mt-1 text-muted-foreground">All B2B orders, newest first. Each order is split by brand. QAPDA can cancel a brand’s part until it is dispatched; its stock goes back to the brand.</p>
        </div>
        {problems.length > 0 && (
          <Card>
            <CardHeader>
              <CardTitle className="flex items-center gap-2">Receiving problems <Badge tone="warning">{problems.length} open</Badge></CardTitle>
              <CardDescription>Decide each within 7 days from the scan log (PRD 20). Decide where the pieces are: with the shop (added to its stock; the brand is paid at day 30), back with the brand, or lost (written off; nobody pays). Both sides see the reason.</CardDescription>
            </CardHeader>
            <CardContent>
              <ul className="divide-y divide-border rounded-md border border-border">
                {problems.map((p) => {
                  const due = new Date(new Date(p.raised_at).getTime() + 7 * 86400000);
                  return (
                    <li key={p.id} className="flex flex-col gap-1 px-3 py-2 text-sm">
                      <span className="font-medium">{PROBLEM_LABEL[p.kind] ?? p.kind} — {name.get(p.org_id) ?? 'Brand'} → {name.get(p.franchisee_id) ?? 'Shop'}{p.kind === 'wrong_shop' ? ` (scanned at ${name.get(p.reported_by_org) ?? 'another shop'})` : ''}</span>
                      <span className="text-muted-foreground">Raised {when(p.raised_at)} · decide by {due.toLocaleDateString('en-IN', { dateStyle: 'medium', timeZone: 'Asia/Kolkata' })}{p.box_serials.length ? ` · box ${p.box_serials.join(', ')}` : ''}</span>
                      {p.pieces.length > 0 && <span className="font-mono text-xs">{p.pieces.length} piece(s): {p.pieces.join(' ')}</span>}
                      <DecideProblem id={p.id} hasPieces={p.pieces.length > 0} />
                    </li>
                  );
                })}
              </ul>
            </CardContent>
          </Card>
        )}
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
