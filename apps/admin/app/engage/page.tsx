import { RATE_LABEL, type Rates } from '@qapda/engage';
import { formatINR } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, staffSession } from '../../lib/shell';
import { CampaignForm, RatesForm } from './forms';

export const dynamic = 'force-dynamic';

export default async function Engage() {
  const s = await staffSession('/engage');
  const sb = await serverSupabase();
  const [{ data: rates }, { data: camps }, { data: out }] = await Promise.all([
    sb.schema('engage').rpc('rates', {}),
    sb.schema('engage').from('campaigns').select('id, org_id, audience, message, recipients, cost_paise, created_at').order('created_at', { ascending: false }).limit(50),
    sb.schema('engage').from('outbox').select('id, phone, body, status, created_at').order('id', { ascending: false }).limit(30),
  ]);
  const r = rates as Rates;
  const list = (camps ?? []) as Array<{ id: string; org_id: string | null; audience: string; message: string; recipients: number; cost_paise: number; created_at: string }>;
  const ids = [...new Set(list.flatMap((c) => (c.org_id ? [c.org_id] : [])))];
  const { data: orgs } = ids.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', ids) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  return (
    <AdminShell s={s} active="/engage">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Wallet, AI & WhatsApp</h1>
          <p className="mt-1 text-muted-foreground">Brands prepay credits (PRD 14.4). The AI model and the WhatsApp provider are not connected yet: AI uses a built-in writer and WhatsApp messages wait in the outbox below.</p>
        </div>
        <Card>
          <CardHeader><CardTitle>Rate card</CardTitle><CardDescription>What each action costs a brand. Changes apply to the next action.</CardDescription></CardHeader>
          <CardContent><RatesForm current={r} labels={RATE_LABEL} /></CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>QAPDA campaign</CardTitle><CardDescription>Free for QAPDA. Only QAPDA and brands can broadcast — shops cannot (PRD 7.2).</CardDescription></CardHeader>
          <CardContent><CampaignForm /></CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Campaigns</CardTitle></CardHeader>
          <CardContent>
            {list.length === 0 ? <p className="text-sm text-muted-foreground">None yet.</p> : (
              <ul className="divide-y divide-border rounded-md border border-border text-sm">
                {list.map((c) => <li key={c.id} className="px-3 py-2">{new Date(c.created_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' })} · <b>{c.org_id ? name.get(c.org_id) ?? 'Brand' : 'QAPDA'}</b> → {c.recipients} {c.audience} · {formatINR(c.cost_paise)}<br /><span className="text-muted-foreground">{c.message}</span></li>)}
              </ul>
            )}
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>WhatsApp outbox</CardTitle><CardDescription>Latest 30 messages. They are sent once the WhatsApp provider is connected.</CardDescription></CardHeader>
          <CardContent>
            <ul className="divide-y divide-border rounded-md border border-border text-sm">
              {((out ?? []) as Array<{ id: number; phone: string; body: string; status: string }>).map((m) => (
                <li key={m.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2"><span>+{m.phone} · {m.body.slice(0, 80)}</span><Badge tone={m.status === 'sent' ? 'success' : 'warning'}>{m.status}</Badge></li>
              ))}
            </ul>
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
