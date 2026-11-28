import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { formatINR, SETTLE_SWITCH, STATEMENT_STATUS, type MyBalance, type Statement } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../lib/shell';
import { StatementDetails } from './detail';

export const dynamic = 'force-dynamic';

export default async function Settlements() {
  const ctx = await brandContext('/settlements');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'settlements')) redirect('/');
  if (!(await screenOn(SETTLE_SWITCH))) return <BrandShell ctx={ctx} active="/settlements"><SwitchedOff name="Settlements" /></BrandShell>;
  const sb = await serverSupabase();
  const [{ data: bal }, { data: sts }, { data: runs }] = await Promise.all([
    sb.schema('settle').rpc('my_balance', { org: ctx.brand.org_id }),
    sb.schema('settle').from('statements').select('*').eq('org_id', ctx.brand.org_id),
    sb.schema('settle').from('runs').select('id, cutoff').order('cutoff', { ascending: false }).limit(52),
  ]);
  const b = bal as MyBalance | null;
  const cut = new Map(((runs ?? []) as Array<{ id: string; cutoff: string }>).map((r) => [r.id, r.cutoff]));
  const rows = ((sts ?? []) as Statement[]).sort((x, y) => (cut.get(y.run_id) ?? '').localeCompare(cut.get(x.run_id) ?? ''));
  return (
    <BrandShell ctx={ctx} active="/settlements">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Settlements</h1>
          <p className="mt-1 text-muted-foreground">You earn your full brand rate on every piece a shop keeps past day 30 (PRD 17.1). It is added on day 30 and paid in the weekly settlement.</p>
        </div>
        <Card>
          <CardHeader><CardTitle>{formatINR(Math.max(b?.balance_paise ?? 0, 0))} owed to you now</CardTitle><CardDescription>Paid in the next weekly settlement.</CardDescription></CardHeader>
        </Card>
        <Card>
          <CardHeader><CardTitle>Weekly statements</CardTitle></CardHeader>
          <CardContent>
            {rows.length === 0 ? <p className="text-sm text-muted-foreground">No statements yet.</p> : (
              <ul className="divide-y divide-border rounded-md border border-border">
                {rows.map((x) => (
                  <li key={x.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                    <span>Week to {new Date(cut.get(x.run_id) ?? '').toLocaleDateString('en-IN', { dateStyle: 'medium' })} · {formatINR(x.amount_paise)}</span>
                    <Badge tone={x.status === 'paid' ? 'success' : 'warning'}>{STATEMENT_STATUS[x.status]}{x.reference ? ` · ${x.reference}` : ''}</Badge>
                    <StatementDetails id={x.id} />
                  </li>
                ))}
              </ul>
            )}
          </CardContent>
        </Card>
      </div>
    </BrandShell>
  );
}
