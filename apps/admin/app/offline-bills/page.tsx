import { formatINR } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, staffSession } from '../../lib/shell';
import { Resolve } from './resolve';

export const dynamic = 'force-dynamic';

interface Problem { id: string; org_id: string; client_ref: string; sold_at: string; codes: string[]; total_paise: number; reason: string; resolved_at: string | null; resolution: string | null }

export default async function OfflineBills() {
  const s = await staffSession('/offline-bills');
  const sb = await serverSupabase();
  const { data } = await sb.schema('pos').from('offline_problems').select('*').order('created_at', { ascending: false }).limit(200);
  const list = (data ?? []) as Problem[];
  const ids = [...new Set(list.map((p) => p.org_id))];
  const { data: orgs } = ids.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', ids) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  const open = list.filter((p) => !p.resolved_at);
  return (
    <AdminShell s={s} active="/offline-bills">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Offline bills to check</h1>
          <p className="mt-1 text-muted-foreground">Cash bills a shop made without internet that could not be recorded as they were (a piece sold online meanwhile, or a price that changed). Decide with the shop and close each with a note (decision 0026).</p>
        </div>
        <Card>
          <CardHeader><CardTitle>Open ({open.length})</CardTitle><CardDescription>Newest first.</CardDescription></CardHeader>
          <CardContent className="flex flex-col gap-3">
            {list.length === 0 ? <p className="text-sm text-muted-foreground">None.</p> : list.map((p) => (
              <div key={p.id} className="flex flex-col gap-2 rounded-md border border-border p-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span><b>{name.get(p.org_id) ?? 'Shop'}</b> · {p.client_ref} · {new Date(p.sold_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' })} · cash {formatINR(p.total_paise)}</span>
                  <Badge tone={p.resolved_at ? 'success' : 'warning'}>{p.resolved_at ? 'Closed' : 'Open'}</Badge>
                </div>
                <span>Pieces: {p.codes.join(', ')}</span>
                <span className="text-muted-foreground">{p.reason}</span>
                {p.resolved_at ? <span>Decided: {p.resolution}</span> : <Resolve id={p.id} />}
              </div>
            ))}
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
