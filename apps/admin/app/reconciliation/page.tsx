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
  const um = await sb.schema('payments').from('unmatched')
    .select('id, org_id, amount_paise, reason, gateway_payment_id, created_at')
    .is('resolved_at', null).order('created_at', { ascending: false }).limit(100);
  const unmatched = (um.data ?? []) as { id: string; org_id: string; amount_paise: number; reason: string; gateway_payment_id: string; created_at: string }[];
  // Customer and automatic refunds Razorpay has not confirmed yet (decision 0042: staff see every case).
  // Failed ones first, newest first, so a new failure is never hidden behind older ones (review of 0069, V5).
  const cols = 'id, org_id, amount_paise, reason, status, attempts, last_error, gateway_refund_id, created_at';
  const [rfFailed, rfOpen] = await Promise.all([
    sb.schema('payments').from('refunds').select(cols, { count: 'exact' }).eq('status', 'failed').order('created_at', { ascending: false }).limit(100),
    sb.schema('payments').from('refunds').select(cols, { count: 'exact' }).in('status', ['queued', 'sending', 'sent']).order('created_at', { ascending: true }).limit(100),
  ]);
  const rf = { error: rfFailed.error ?? rfOpen.error, data: [...(rfFailed.data ?? []), ...(rfOpen.data ?? [])] };
  const refundCount = (rfFailed.count ?? 0) + (rfOpen.count ?? 0), failedCount = rfFailed.count ?? 0;
  const refunds = (rf.data ?? []) as { id: string; org_id: string; amount_paise: number; reason: string; status: string; attempts: number; last_error: string | null; gateway_refund_id: string | null; created_at: string }[];
  const orgIds = [...new Set([...unmatched.map((u) => u.org_id), ...refunds.map((f) => f.org_id)])];
  const orgs = orgIds.length ? (await sb.schema('identity').from('organisations').select('id, name').in('id', orgIds)).data ?? [] : [];
  const orgName = new Map(orgs.map((o: { id: string; name: string }) => [o.id, o.name]));
  return (
    <AdminShell s={s} active="/reconciliation">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Daily reconciliation</h1>
          <p className="mt-1 text-muted-foreground">Every gateway payment of the day and the ledger entry it must have produced. Anything that does not match is listed — check it the next morning. When Razorpay is connected, its settlement report is added here.</p>
          <form className="mt-3 flex gap-2 text-sm"><input type="date" name="day" defaultValue={day} className="rounded-md border border-border bg-background px-2 py-1" /><button className="rounded-md border border-border px-3 py-1">Show</button></form>
        </div>
        <Card>
          <CardHeader>
            <CardTitle>Razorpay money not matched to a payment <Badge tone={unmatched.length ? 'danger' : 'success'}>{unmatched.length}</Badge></CardTitle>
            <CardDescription>Razorpay took this money, but the QAPDA payment was already cancelled or already paid. Nothing is in the books for it. Each is refunded in full automatically within 15 minutes (decision 0042); it leaves this list once Razorpay confirms the refund.</CardDescription>
          </CardHeader>
          <CardContent className="text-sm">{um.error ? <p className="text-destructive">{um.error.message}</p> : unmatched.length === 0 ? <p className="text-muted-foreground">None.</p>
            : unmatched.map((u) => <p key={u.id}>{new Date(u.created_at).toLocaleString('en-IN')} · {orgName.get(u.org_id) ?? '—'} · <b>{formatINR(u.amount_paise)}</b> · {u.reason} · Razorpay {u.gateway_payment_id}</p>)}</CardContent>
        </Card>
        <Card>
          <CardHeader>
            <CardTitle>Refunds not yet confirmed by Razorpay <Badge tone={failedCount ? 'danger' : refundCount ? 'warning' : 'success'}>{failedCount ? `${failedCount} failed · ${refundCount}` : refundCount}</Badge></CardTitle>
            <CardDescription>Money going back to a customer's payment (cancelled order, Try and Buy at the door, customer return) or unmatched money. Sent every 15 minutes; normal refunds take 5–7 days at the bank. A failed one needs staff: check it in the Razorpay dashboard.</CardDescription>
          </CardHeader>
          <CardContent className="text-sm">{rf.error ? <p className="text-destructive">{rf.error.message}</p> : refunds.length === 0 ? <p className="text-muted-foreground">None.</p>
            : refunds.map((f) => <p key={f.id}>{new Date(f.created_at).toLocaleString('en-IN')} · {orgName.get(f.org_id) ?? '—'} · <b>{formatINR(f.amount_paise)}</b> · {f.reason} · <b>{f.status}</b>{f.attempts > 1 ? ` (tried ${f.attempts}×)` : ''}{f.last_error ? ` — ${f.last_error}` : ''}{f.gateway_refund_id ? ` · Razorpay ${f.gateway_refund_id}` : ''}</p>)}</CardContent>
        </Card>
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
