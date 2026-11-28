import { notFound, redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { INVENTORY_SWITCHES } from '@qapda/inventory-qr';
import { serverSupabase } from '@qapda/supabase/server';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../../../lib/shell';
import { PackingStation, type PackLine } from './packing-station';

export const dynamic = 'force-dynamic';

export default async function Pack({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const ctx = await brandContext(`/orders/${id}/pack`);
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'packing')) redirect('/');
  if (!(await screenOn(INVENTORY_SWITCHES.boxLabels))) return <BrandShell ctx={ctx} active="/orders"><SwitchedOff name="Packing station" /></BrandShell>;
  const sb = await serverSupabase();
  const { data: sub } = await sb.schema('orders').from('sub_orders').select('id, status').eq('id', id).maybeSingle<{ id: string; status: string }>();
  if (!sub) notFound();
  if (sub.status !== 'packing') redirect(`/orders/${id}`);
  const [{ data: lines }, { data: packed }, { data: ship }] = await Promise.all([
    sb.schema('orders').from('order_lines').select('id, unit_code, unit_name, product_name, boxes, pieces_per_box, contents').eq('sub_order_id', id),
    sb.schema('orders').from('packed_boxes').select('line_id, box_serial').eq('sub_order_id', id).is('unpacked_at', null),
    sb.schema('orders').rpc('ship_to', { sub: id }),
  ]);
  const done = new Map<string, number>();
  for (const p of (packed ?? []) as Array<{ line_id: string }>) done.set(p.line_id, (done.get(p.line_id) ?? 0) + 1);
  const to = ship as { name: string; address: string | null } | null;
  return (
    <BrandShell ctx={ctx} active="/orders">
      <div className="flex max-w-4xl flex-col gap-6">
        <div>
          <a href={`/orders/${id}`} className="text-sm text-muted-foreground hover:underline">← Order</a>
          <h1 className="mt-1 text-2xl font-semibold">Packing station — {to?.name ?? 'Shop'}</h1>
          <p className="mt-1 text-muted-foreground">Scan every piece into the box. A box seals only when it holds exactly what the order says (PRD 16.2). Each sealed box prints its own label.</p>
        </div>
        <PackingStation subId={id} brandName={ctx.brand.org_name} shopName={to?.name ?? 'Shop'} shopAddress={to?.address ?? null}
          totalBoxes={((lines ?? []) as PackLine[]).reduce((a, l) => a + l.boxes, 0)}
          lines={((lines ?? []) as PackLine[]).map((l) => ({ ...l, packed: done.get(l.id) ?? 0 }))} />
      </div>
    </BrandShell>
  );
}
