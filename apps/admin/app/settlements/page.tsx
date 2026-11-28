import { formatINR, SETTLE_SWITCH, STATEMENT_STATUS, type Statement } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../lib/shell';
import { PayoutAction, RecoverAction, RunButtons } from './actions';
import { DecideDispute } from './disputes';

export const dynamic = 'force-dynamic';

export default async function Settlements() {
  const s = await staffSession('/settlements');
  if (!(await screenOn(SETTLE_SWITCH))) return <AdminShell s={s} active="/settlements"><SwitchedOff name="Settlement runs" /></AdminShell>;
  const sb = await serverSupabase();
  const [{ data: runs }, { data: sts }, { data: d30 }] = await Promise.all([
    sb.schema('settle').from('runs').select('id, cutoff, created_at').order('created_at', { ascending: false }).limit(8),
    sb.schema('settle').from('statements').select('*').order('amount_paise', { ascending: false }).limit(500),
    sb.schema('settle').from('day30_runs').select('run_at, pieces, brand_paise').order('run_at', { ascending: false }).limit(5),
  ]);
  const { data: disp } = await sb.schema('settle').from('disputes').select('*').eq('status', 'open').order('raised_at');
  const disputes = (disp ?? []) as Array<{ statement_id: string; org_id: string; reason: string; raised_at: string }>;
  const statements = (sts ?? []) as Statement[];
  const ids = [...new Set(statements.map((x) => x.org_id))];
  const { data: orgs } = ids.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', ids) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  const now = new Date().toISOString();
  return (
    <AdminShell s={s} active="/settlements">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Settlement runs</h1>
          <p className="mt-1 text-muted-foreground">Day 30: every piece still with a shop 30 days after receipt is owed to its brand (first stock from the fee, refills from the refill payment) — runs daily on its own. Weekly: one statement per brand and shop. Pay payouts by bank transfer and record the UTR here (RazorpayX payouts plug in here later). Shops with a due have 3 days to pay by UPI; after that recover it from the fee.</p>
        </div>
        <Card><CardContent className="pt-6"><RunButtons /></CardContent></Card>
        {disputes.length > 0 && (
          <Card>
            <CardHeader><CardTitle>Disputed statements ({disputes.length})</CardTitle><CardDescription>Held: no payout or recovery until decided. Decide within 7 days from the piece scan log (PRD 20.5).</CardDescription></CardHeader>
            <CardContent className="flex flex-col gap-3">{disputes.map((d) => (
              <div key={d.statement_id} className="flex flex-col gap-2 rounded-md border border-border p-3 text-sm">
                <span><b>{name.get(d.org_id) ?? 'Party'}</b> · raised {when(d.raised_at)} · “{d.reason}”{Date.now() - Date.parse(d.raised_at) > 7 * 86400_000 ? <Badge tone="danger">Over 7 days — decide now</Badge> : null}</span>
                <DecideDispute id={d.statement_id} />
              </div>))}
            </CardContent>
          </Card>
        )}
        {(d30 ?? []).length > 0 && (
          <Card>
            <CardHeader><CardTitle>Day-30 closes</CardTitle></CardHeader>
            <CardContent><ul className="text-sm">{(d30 as Array<{ run_at: string; pieces: number; brand_paise: number }>).map((r) => <li key={r.run_at}>{when(r.run_at)} · {r.pieces} piece(s) · brands owed {formatINR(r.brand_paise)}</li>)}</ul></CardContent>
          </Card>
        )}
        {((runs ?? []) as Array<{ id: string; cutoff: string }>).map((r) => {
          const rows = statements.filter((x) => x.run_id === r.id);
          const pay = rows.filter((x) => x.direction === 'payout'); const due = rows.filter((x) => x.direction === 'due');
          return (
            <Card key={r.id}>
              <CardHeader>
                <CardTitle>Week to {when(r.cutoff)}</CardTitle>
                <CardDescription>Payouts {formatINR(pay.reduce((a, x) => a + x.amount_paise, 0))} ({pay.filter((x) => x.status === 'open' || x.status === 'processing').length} open) · Dues {formatINR(due.reduce((a, x) => a + x.amount_paise, 0))}</CardDescription>
              </CardHeader>
              <CardContent>
                {rows.length === 0 ? <p className="text-sm text-muted-foreground">Nothing to settle.</p> : (
                  <ul className="divide-y divide-border rounded-md border border-border">
                    {rows.map((x) => (
                      <li key={x.id} className="flex flex-col gap-2 px-3 py-2 text-sm">
                        <span className="flex flex-wrap items-center gap-2">
                          <span className="font-medium">{name.get(x.org_id) ?? 'Party'}</span> <Badge>{x.party}</Badge>
                          {x.direction === 'payout' ? <span>QAPDA pays {formatINR(x.amount_paise)}</span> : <span>Owes QAPDA {formatINR(x.amount_paise)} by {x.due_by ? when(x.due_by) : ''}</span>}
                          <Badge tone={x.status === 'open' ? 'warning' : 'success'}>{STATEMENT_STATUS[x.status]}{(x.status === 'recovered' || x.status === 'part_recovered') && x.recovered_paise != null ? ` · ${formatINR(x.recovered_paise)} taken` : ''}{x.reference && x.reference !== 'gateway' ? ` · ${x.reference}` : ''}</Badge>
                        </span>
                        {x.direction === 'payout' && (x.status === 'open' || x.status === 'processing') ? <PayoutAction id={x.id} processing={x.status === 'processing'} approved={!!(x as Statement & { approved_by?: string | null }).approved_by} /> : null}
                        {x.direction === 'due' && x.status === 'open' && x.due_by && x.due_by < now ? <RecoverAction id={x.id} /> : null}
                      </li>
                    ))}
                  </ul>
                )}
              </CardContent>
            </Card>
          );
        })}
      </div>
    </AdminShell>
  );
}
