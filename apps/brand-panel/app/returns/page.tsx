import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { formatINR } from '@qapda/ledger';
import { RETURNS_SWITCH } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../lib/shell';
import { InspectReturn } from './inspect';

export const dynamic = 'force-dynamic';

interface Ret { id: string; org_id: string; purpose: 'replace' | 'exit'; box_serial: string; pieces: string[]; mrp_paise: number; status: string;
  accepted: string[] | null; missing: string[] | null; accepted_mrp: number | null; sent_at: string | null; inspected_at: string | null }

export default async function Returns() {
  const ctx = await brandContext('/returns');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'returns')) redirect('/');
  if (!(await screenOn(RETURNS_SWITCH))) return <BrandShell ctx={ctx} active="/returns"><SwitchedOff name="Returns" /></BrandShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('orders').from('returns').select('id, org_id, purpose, box_serial, pieces, mrp_paise, status, accepted, missing, accepted_mrp, sent_at, inspected_at')
    .eq('brand_id', ctx.brand.org_id).in('status', ['sent', 'inspected']).order('sent_at', { ascending: false }).limit(100);
  const rets = (data ?? []) as Ret[];
  const canInspect = ['brand_owner', 'packing', 'returns_desk'].includes(ctx.brand.role);
  const coming = rets.filter((r) => r.status === 'sent');
  const done = rets.filter((r) => r.status === 'inspected');
  return (
    <BrandShell ctx={ctx} active="/returns">
      <div className="flex max-w-4xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Returns</h1>
          <p className="mt-1 text-muted-foreground">Boxes shops send back within 30 days (PRD 16.5, 18.2). When a box arrives, scan every piece in it. Pieces you scan go back into your stock to sell again; pieces not in the box are raised to QAPDA. You are paid only for pieces that stay with the shop past day 30.</p>
        </div>
        <Card>
          <CardHeader><CardTitle>{coming.length ? `${coming.length} box${coming.length > 1 ? 'es' : ''} on the way` : 'No return boxes on the way'}</CardTitle></CardHeader>
          {coming.length > 0 && (
            <CardContent className="flex flex-col gap-4">
              {coming.map((r) => (
                <div key={r.id} className="rounded-md border border-border p-3 text-sm">
                  <p className="flex flex-wrap items-center gap-2 font-medium">Box <span className="font-mono">{r.box_serial}</span> <Badge>{r.purpose === 'exit' ? 'Refund (shop leaving)' : 'Replace'}</Badge></p>
                  <p className="text-muted-foreground">{r.pieces.length} pieces · {formatINR(r.mrp_paise)} at MRP · sent {r.sent_at ? new Date(r.sent_at).toLocaleDateString('en-IN', { dateStyle: 'medium' }) : ''}</p>
                  {canInspect ? <InspectReturn returnId={r.id} pieces={r.pieces} /> : null}
                </div>
              ))}
            </CardContent>
          )}
        </Card>
        {done.length > 0 && (
          <Card>
            <CardHeader><CardTitle>Checked</CardTitle><CardDescription>Newest first.</CardDescription></CardHeader>
            <CardContent>
              <ul className="divide-y divide-border rounded-md border border-border">
                {done.map((r) => (
                  <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                    <span><span className="font-mono">{r.box_serial}</span> · {r.accepted?.length ?? 0} of {r.pieces.length} back in stock ({formatINR(r.accepted_mrp ?? 0)})</span>
                    {r.missing?.length ? <Badge tone="warning">{r.missing.length} missing — QAPDA deciding</Badge> : <Badge tone="success">Complete</Badge>}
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
