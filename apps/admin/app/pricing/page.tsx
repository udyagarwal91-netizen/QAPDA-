import { TERMS_LABEL, type Negotiation, type PriceRule } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, staffSession, when } from '../../lib/shell';
import { DecideTerms, PriceRuleForm, StopRule, TerritoryForm } from './forms';

export const dynamic = 'force-dynamic';

export default async function Pricing() {
  const s = await staffSession('/pricing');
  const sb = await serverSupabase();
  const [{ data: rules }, { data: orgs }, { data: terr }, { data: negs }] = await Promise.all([
    sb.schema('catalog').from('price_rules').select('*').order('created_at', { ascending: false }).limit(50),
    sb.schema('identity').from('organisations').select('id, name, kind').in('kind', ['brand', 'franchisee']).eq('status', 'approved').order('name'),
    sb.schema('b2c').from('territories').select('org_id, lat, lng, radius_m, city_type'),
    sb.schema('orders').from('negotiations').select('*').order('created_at', { ascending: false }).limit(50),
  ]);
  const all = (orgs ?? []) as Array<{ id: string; name: string; kind: string }>;
  const name = new Map(all.map((o) => [o.id, o.name]));
  const now = new Date().toISOString();
  const live = (r: PriceRule) => !r.stopped_at && r.starts_at <= now && (!r.ends_at || r.ends_at > now);
  return (
    <AdminShell s={s} active="/pricing">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Prices, territories and requests</h1>
          <p className="mt-1 text-muted-foreground">QAPDA fixes the selling price of brand goods (up to MRP) online and in shops (PRD 17.3). Online, an offer comes out of QAPDA's cut — the shop is paid as if sold at MRP; in the shop it comes from the shop's margin. The brand rate is never cut.</p>
        </div>
        <Card><CardHeader><CardTitle>New offer</CardTitle></CardHeader><CardContent><PriceRuleForm brands={all.filter((o) => o.kind === 'brand')} /></CardContent></Card>
        <Card>
          <CardHeader><CardTitle>Offers</CardTitle></CardHeader>
          <CardContent><ul className="divide-y divide-border text-sm">
            {((rules ?? []) as PriceRule[]).map((r) => (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 py-2">
                <span>{r.name} · {r.discount_bps / 100}% off · {r.scope === 'all' ? 'all brand goods' : r.scope === 'brand' ? name.get(r.scope_ref) ?? 'brand' : `category ${r.scope_ref}`} · {when(r.starts_at)}{r.ends_at ? ` → ${when(r.ends_at)}` : ''}</span>
                <span className="flex items-center gap-2">{r.stopped_at ? <Badge>stopped</Badge> : live(r) ? <Badge tone="success">live</Badge> : <Badge tone="warning">scheduled</Badge>}{!r.stopped_at && <StopRule id={r.id} />}</span>
              </li>
            ))}
          </ul></CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Shop territories</CardTitle><CardDescription>Protected catchments (PRD 19.6): online orders from inside go to the home shop first; if another shop fulfils, the home shop earns 3%. Catchments may not overlap. Map drawing and PIN-code lists come with the maps integration.</CardDescription></CardHeader>
          <CardContent className="flex flex-col gap-4">
            <TerritoryForm shops={all.filter((o) => o.kind === 'franchisee')} />
            <ul className="text-sm">{((terr ?? []) as Array<{ org_id: string; lat: number; lng: number; radius_m: number; city_type: string }>).map((t) => (
              <li key={t.org_id}>{name.get(t.org_id) ?? 'Shop'} · {t.lat.toFixed(4)}, {t.lng.toFixed(4)} · {t.radius_m} m · {t.city_type}</li>))}</ul>
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Requests from shops</CardTitle><CardDescription>A shop asks for a better refill margin or a lower online cut; QAPDA has the final say. Accepted terms apply from now and are logged.</CardDescription></CardHeader>
          <CardContent><ul className="flex flex-col gap-3 text-sm">
            {((negs ?? []) as Negotiation[]).map((n) => (
              <li key={n.id} className="flex flex-col gap-2 rounded-md border border-border p-3">
                <span>{name.get(n.org_id) ?? 'Shop'} · {TERMS_LABEL[n.kind]}: now {n.current_bps != null ? `${n.current_bps / 100}%` : '—'}, asks {n.asked_bps / 100}%{n.reason ? ` — “${n.reason}”` : ''} <Badge tone={n.status === 'open' ? 'warning' : 'neutral'}>{n.status}{n.final_bps != null ? ` ${n.final_bps / 100}%` : ''}</Badge></span>
                {n.status === 'open' && <DecideTerms id={n.id} asked={n.asked_bps} />}
              </li>))}
          </ul></CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
