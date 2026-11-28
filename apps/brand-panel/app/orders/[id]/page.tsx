import { notFound, redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { formatINR } from '@qapda/ledger';
import { ORDER_SWITCHES, PROBLEM_LABEL } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../../lib/shell';
import { ORDER_STATUS } from '../../../lib/order-status';
import { StartPacking } from './start-packing';

export const dynamic = 'force-dynamic';

interface Line { id: string; unit_code: string; unit_name: string | null; product_name: string; boxes: number; pieces_per_box: number;
  contents: Array<{ code: string; colour: string | null; size: string; qty: number }>; box_mrp_paise: number; line_mrp_paise: number }

export default async function OrderDetail({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const ctx = await brandContext(`/orders/${id}`);
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'orders')) redirect('/');
  if (!(await screenOn(ORDER_SWITCHES.cart))) return <BrandShell ctx={ctx} active="/orders"><SwitchedOff name="Orders" /></BrandShell>;
  const sb = await serverSupabase();
  const { data: sub } = await sb.schema('orders').from('sub_orders').select('id, status, total_mrp_paise, total_brand_paise, pieces, created_at, cancel_reason').eq('id', id).maybeSingle<{ id: string; status: string; total_mrp_paise: number; total_brand_paise: number; pieces: number; created_at: string; cancel_reason: string | null }>();
  if (!sub) notFound();
  const [{ data: lines }, { data: picks }, { data: ship }, { data: probs }, { data: packed }] = await Promise.all([
    sb.schema('orders').from('order_lines').select('id, unit_code, unit_name, product_name, boxes, pieces_per_box, contents, box_mrp_paise, line_mrp_paise').eq('sub_order_id', id),
    sb.schema('orders').from('line_skus').select('sku_code, qty, brand_rate_paise').eq('sub_order_id', id).order('sku_code'),
    sb.schema('orders').rpc('ship_to', { sub: id }),
    sb.schema('orders').from('discrepancies').select('id, kind, status, box_serials, pieces, raised_at').eq('sub_order_id', id).order('raised_at'),
    sb.schema('orders').from('packed_boxes').select('box_serial').eq('sub_order_id', id).is('unpacked_at', null),
  ]);
  const problems = (probs ?? []) as Array<{ id: string; kind: string; status: string; box_serials: string[]; pieces: string[]; raised_at: string }>;
  const to = ship as { name: string; address: string | null } | null;
  const pickTotals = new Map<string, { qty: number; rate: number }>();
  for (const p of (picks ?? []) as Array<{ sku_code: string; qty: number; brand_rate_paise: number }>) {
    const x = pickTotals.get(p.sku_code) ?? { qty: 0, rate: p.brand_rate_paise };
    pickTotals.set(p.sku_code, { qty: x.qty + p.qty, rate: p.brand_rate_paise });
  }
  const st = ORDER_STATUS[sub.status];
  return (
    <BrandShell ctx={ctx} active="/orders">
      <div className="flex max-w-4xl flex-col gap-6">
        <div>
          <a href="/orders" className="text-sm text-muted-foreground hover:underline">← Orders</a>
          <h1 className="mt-1 flex flex-wrap items-center gap-2 text-2xl font-semibold">{to?.name ?? 'Shop'} <Badge tone={st?.tone ?? 'neutral'}>{st?.label ?? sub.status}</Badge></h1>
          <p className="mt-1 text-muted-foreground">Ordered {new Date(sub.created_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Kolkata' })} · {sub.pieces} pieces · {formatINR(sub.total_brand_paise)} at your rate ({formatINR(sub.total_mrp_paise)} at MRP)</p>
          {sub.cancel_reason && <p className="mt-1 text-danger">Cancelled: {sub.cancel_reason}</p>}
        </div>
        <Card><CardHeader><CardTitle>Ship to</CardTitle><CardDescription>{to?.name}{to?.address ? ` — ${to.address}` : ''}. Forward freight is paid by QAPDA.</CardDescription></CardHeader></Card>
        <Card>
          <CardHeader><CardTitle>Boxes to pack</CardTitle><CardDescription>Each box holds exactly what is listed. The packing station will check every piece by its QR (next step).</CardDescription></CardHeader>
          <CardContent className="flex flex-col gap-4">
            {((lines ?? []) as Line[]).map((l) => (
              <div key={l.id} className="rounded-md border border-border p-3 text-sm">
                <p className="font-medium">{l.boxes} × {l.product_name} — {l.unit_name ?? l.unit_code} <span className="font-mono text-muted-foreground">{l.unit_code}</span></p>
                <p className="text-muted-foreground">Each box ({l.pieces_per_box} pcs): {l.contents.map((c) => `${c.code} × ${c.qty}`).join(', ')}</p>
              </div>
            ))}
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Pick list</CardTitle><CardDescription>Total pieces of each SKU for this order.</CardDescription></CardHeader>
          <CardContent>
            <table className="w-full text-sm">
              <thead className="text-left text-muted-foreground"><tr><th className="py-1 font-medium">SKU</th><th className="py-1 font-medium">Pieces</th><th className="py-1 font-medium">Your rate</th></tr></thead>
              <tbody>{[...pickTotals.entries()].map(([code, x]) => (
                <tr key={code} className="border-t border-border"><td className="py-1.5 font-mono">{code}</td><td className="py-1.5">{x.qty}</td><td className="py-1.5">{formatINR(x.rate)}</td></tr>
              ))}</tbody>
            </table>
          </CardContent>
        </Card>
        {sub.status === 'placed' && (ctx.brand.role === 'brand_owner' || ctx.brand.role === 'packing') && <StartPacking subId={sub.id} />}
        {sub.status === 'packing' && (ctx.brand.role === 'brand_owner' || ctx.brand.role === 'packing') && (
          <div><a href={`/orders/${sub.id}/pack`} className="inline-flex h-10 items-center rounded-md bg-primary px-4 text-sm font-medium text-primary-foreground hover:opacity-90">Open the packing station</a></div>
        )}
        {sub.status === 'dispatched' && <p className="text-success">Dispatched ({(packed ?? []).length} boxes). The shop receives it by scanning each box label.</p>}
        {sub.status === 'received' && <p className="text-success">Received by the shop. Each piece’s 30-day return window has started.</p>}
        {problems.length > 0 && (
          <Card>
            <CardHeader><CardTitle>Receiving problems</CardTitle><CardDescription>Raised by the shop or the system. QAPDA decides each one within 7 days from the scan log.</CardDescription></CardHeader>
            <CardContent>
              <ul className="flex flex-col gap-2 text-sm">
                {problems.map((p) => (
                  <li key={p.id} className="rounded-md border border-border p-3">
                    <p className="flex items-center gap-2 font-medium">{PROBLEM_LABEL[p.kind] ?? p.kind} <Badge tone={p.status === 'open' ? 'warning' : 'success'}>{p.status === 'open' ? 'QAPDA deciding' : 'Decided'}</Badge></p>
                    <p className="text-muted-foreground">{new Date(p.raised_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Kolkata' })}
                      {p.box_serials.length ? ` · box ${p.box_serials.join(', ')}` : ''}</p>
                    {p.pieces.length > 0 && <p className="font-mono text-xs">{p.pieces.join(' ')}</p>}
                  </li>
                ))}
              </ul>
            </CardContent>
          </Card>
        )}
      </div>
    </BrandShell>
  );
}
