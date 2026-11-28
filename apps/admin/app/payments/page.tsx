import { formatINR } from '@qapda/ledger';
import { GATEWAY_LABEL, type GatewaySetting } from '@qapda/pos';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, staffSession, when } from '../../lib/shell';
import { FreightForm } from './freight-form';
import { GatewayForm } from './gateway-form';

export const dynamic = 'force-dynamic';

interface Payment { id: string; org_id: string; purpose: string; amount_paise: number; fee_paise: number | null; method: string; gateway: string; status: string; created_at: string; failure_reason: string | null }
const TONE: Record<string, 'warning' | 'success' | 'danger'> = { created: 'warning', captured: 'success', failed: 'danger' };

export default async function Payments() {
  const s = await staffSession('/payments');
  const sb = await serverSupabase();
  const [{ data: setting }, { data: rows }, { data: freight }] = await Promise.all([
    sb.schema('config').from('settings').select('value').eq('key', 'payment_gateway').maybeSingle<{ value: GatewaySetting }>(),
    sb.schema('payments').from('payments').select('id, org_id, purpose, amount_paise, fee_paise, method, gateway, status, created_at, failure_reason').order('created_at', { ascending: false }).limit(100),
    sb.schema('config').from('settings').select('value').eq('key', 'reverse_freight_per_box').maybeSingle<{ value: { paise: string } }>(),
  ]);
  const current: GatewaySetting = setting?.value ?? { mode: 'off', fee_bps: 200 };
  const list = (rows ?? []) as Payment[];
  const ids = [...new Set(list.map((p) => p.org_id))];
  const { data: orgs } = ids.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', ids) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  const captured = list.filter((p) => p.status === 'captured');
  return (
    <AdminShell s={s} active="/payments">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Payments</h1>
          <p className="mt-1 text-muted-foreground">Now: {GATEWAY_LABEL[current.mode]}, fee {(current.fee_bps / 100).toFixed(2)}%. Captured payments post to the ledger; the shop is paid the full amount in the weekly settlement; QAPDA pays the gateway fee (decision 0027).</p>
        </div>
        <GatewayForm current={current} />
        <FreightForm currentPaise={Number(freight?.value.paise ?? 0)} />
        <Card>
          <CardHeader>
            <CardTitle>Latest payments</CardTitle>
            <CardDescription>{captured.length} captured · {formatINR(captured.reduce((a, p) => a + p.amount_paise, 0))} · fees {formatINR(captured.reduce((a, p) => a + (p.fee_paise ?? 0), 0))}</CardDescription>
          </CardHeader>
          <CardContent>
            {list.length === 0 ? <p className="text-sm text-muted-foreground">No payments yet.</p> : (
              <ul className="divide-y divide-border rounded-md border border-border">
                {list.map((p) => (
                  <li key={p.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                    <span>{name.get(p.org_id) ?? 'Shop'} · {p.purpose === 'pos_sale' ? 'Shop sale' : p.purpose === 'refill' ? 'Refill' : p.purpose} · {p.method.toUpperCase()} · {formatINR(p.amount_paise)}{p.fee_paise != null ? ` (fee ${formatINR(p.fee_paise)})` : ''}</span>
                    <span className="flex items-center gap-2 text-muted-foreground">{when(p.created_at)} {p.gateway === 'mock' && <Badge>test</Badge>}<Badge tone={TONE[p.status]}>{p.status}</Badge></span>
                  </li>
                ))}
              </ul>
            )}
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
