import { serverSupabase } from '@qapda/supabase/server';
import type { AuditRow } from '@qapda/auth';
import { Card, CardContent } from '@qapda/ui';
import { AdminShell, staffSession, when } from '../../lib/shell';

export const dynamic = 'force-dynamic';

export default async function Audit({ searchParams }: { searchParams: Promise<{ action?: string }> }) {
  const s = await staffSession('/audit');
  const { action } = await searchParams;
  const sb = await serverSupabase();
  const { data, error } = await sb.schema('identity').rpc('audit_log', { only_action: action || null, max_rows: 300 });
  const rows = (data ?? []) as AuditRow[];
  const short = (v: unknown) => { const t = v == null ? '' : JSON.stringify(v); return t.length > 140 ? t.slice(0, 140) + '…' : t; };
  return (
    <AdminShell s={s} active="/audit">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Audit log</h1>
          <p className="mt-1 text-muted-foreground">Every change, who made it and when (PRD 23). Never edited. {action ? <>Showing <b>{action}</b> · <a className="underline" href="/audit">show all</a></> : 'Newest 300. Click an action to filter.'}</p>
        </div>
        {error && <p className="text-danger">{error.message}</p>}
        <Card><CardContent className="pt-6">
          <ul className="divide-y divide-border text-sm">
            {rows.map((r, i) => (
              <li key={i} className="flex flex-col gap-0.5 py-2">
                <span><a className="font-medium underline-offset-4 hover:underline" href={`/audit?action=${encodeURIComponent(r.action)}`}>{r.action}</a> · {r.org ?? 'QAPDA'} · {r.by ? `+${r.by}` : 'system'} · {when(r.at)}</span>
                <span className="font-mono text-xs text-muted-foreground">{r.target} {short(r.after)}</span>
              </li>
            ))}
          </ul>
        </CardContent></Card>
      </div>
    </AdminShell>
  );
}
