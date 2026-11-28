import { formatINR, type Reconciliation } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, staffSession } from '../../lib/shell';

export const dynamic = 'force-dynamic';

/** Daily reconciliation (PRD 20.5; decision 0039): each captured payment against the ledger entry it must produce. */
export default async function Recon({ searchParams }: { searchParams: Promise<{ day?: string }> }) {
  const s = await staffSession('/reconciliation');
  const q = await searchParams;
  const today = new Date(Date.now() + 5.5 * 3600_000).toISOString().slice(0, 10);
  const day = /^\d{4}-\d{2}-\d{2}$/.test(q.day ?? '') ? q.day! : today;
  const sb = await serverSupabase();
  const { data, error } = await sb.schema('settle').rpc('reconciliation', { day });
  const r = data as Reconciliation | null;
  return (
    <AdminShell s={s} active="/reconciliation">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Daily reconciliation</h1>
          <p className="mt-1 text-muted-foreground">Every gateway payment of the day and the ledger entry it must have produced. Anything that does not match is listed — check it the next morning. When Razorpay is connected, its settlement report is added here.</p>
          <form className="mt-3 flex gap-2 text-sm"><input type="date" name="day" defaultValue={day} className="rounded-md border border-border bg-background px-2 py-1" /><button className="rounded-md border border-border px-3 py-1">Show</button></form>
        </div>
        {error ? <p className="text-sm text-destructive">{error.message}</p> : r && (<>
          <Card>
            <CardHeader><CardTitle>{r.captured_count} payments · {formatINR(r.captured_paise)}</CardTitle><CardDescription>Gateway fees {formatINR(r.fees_paise)} (paid by QAPDA)</CardDescription></CardHeader>
            <CardContent className="text-sm">{Object.entries(r.by_purpose).map(([k, v]) => <p key={k}>{k}: {formatINR(v)}</p>)}</CardContent>
          </Card>
          <Card>
            <CardHeader><CardTitle>Mismatches <Badge tone={r.mismatches.length ? 'danger' : 'success'}>{r.mismatches.length}</Badge></CardTitle></CardHeader>
            <CardContent className="text-sm">{r.mismatches.length === 0 ? <p className="text-muted-foreground">Everything matches.</p>
              : r.mismatches.map((m) => <p key={m.payment}>{m.purpose} · {formatINR(m.amount_paise)} · {m.status} — <b>{m.problem}</b> · {m.payment}</p>)}</CardContent>
          </Card>
        </>)}
      </div>
    </AdminShell>
  );
}
