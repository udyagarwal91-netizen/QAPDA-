import { ADMIN_SWITCHES, formatBps, RATE_LEVEL_LABEL, type RateLevel } from '@qapda/catalog';
import { formatINR } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../lib/shell';
import { RateForm, RemoveOverride } from './rate-form';

export const dynamic = 'force-dynamic';

interface Rule { id: string; seq: number; scope: RateLevel; scope_ref: string; bps: number | null; starts_at: string; set_at: string; note: string | null }

export default async function Rates() {
  const s = await staffSession('/rates');
  if (!(await screenOn(ADMIN_SWITCHES.rateSettings))) return <AdminShell s={s} active="/rates"><SwitchedOff name="Rate settings" /></AdminShell>;
  const sb = await serverSupabase();
  const [{ data: rules }, { data: tiers }, { data: orgs }, { data: cats }] = await Promise.all([
    sb.schema('catalog').from('rate_rules').select('id, seq, scope, scope_ref, bps, starts_at, set_at, note').order('seq', { ascending: false }),
    sb.schema('franchise').from('fee_tiers').select('id, fee_paise, retired_at').order('fee_paise'),
    sb.schema('identity').from('organisations').select('id, name, kind').in('kind', ['brand', 'franchisee']).order('name'),
    sb.schema('catalog').from('products').select('category').not('category', 'is', null),
  ]);
  const all = (rules ?? []) as Rule[];
  const tierList = (tiers ?? []) as Array<{ id: string; fee_paise: number; retired_at: string | null }>;
  const orgList = (orgs ?? []) as Array<{ id: string; name: string; kind: string }>;
  const categories = [...new Set(((cats ?? []) as Array<{ category: string }>).map((c) => c.category.trim()))].sort();
  const now = Date.now();
  const label = (r: Pick<Rule, 'scope' | 'scope_ref'>) =>
    r.scope === 'global' ? 'Everyone'
      : r.scope === 'tier' ? `${formatINR(tierList.find((t) => t.id === r.scope_ref)?.fee_paise ?? 0)} fee tier`
      : r.scope === 'category' ? r.scope_ref.replace(/\b\w/g, (c) => c.toUpperCase())
      : orgList.find((o) => o.id === r.scope_ref)?.name ?? r.scope_ref;
  // In force now: latest started row per level+target, if it is not a removal.
  const seen = new Set<string>();
  const current: Rule[] = [];
  for (const r of [...all].filter((r) => Date.parse(r.starts_at) <= now).sort((a, b) => Date.parse(b.starts_at) - Date.parse(a.starts_at) || b.seq - a.seq)) {
    const k = r.scope + '|' + r.scope_ref;
    if (seen.has(k)) continue;
    seen.add(k);
    if (r.bps !== null) current.push(r);
  }
  const order: RateLevel[] = ['global', 'brand', 'category', 'tier', 'retailer'];
  current.sort((a, b) => order.indexOf(a.scope) - order.indexOf(b.scope) || label(a).localeCompare(label(b)));

  return (
    <AdminShell s={s} active="/rates">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Rate settings — refill margin</h1>
          <p className="mt-1 text-muted-foreground">
            The retailer’s margin when he refills (PRD 17.2). The most specific setting wins:
            <strong> retailer → fee tier → category → brand → global</strong>. Changes apply to new orders only; orders keep the margin they were placed with.
          </p>
        </div>
        <Card>
          <CardHeader><CardTitle>In force now</CardTitle></CardHeader>
          <CardContent>
            <ul className="divide-y divide-border rounded-md border border-border">
              {current.map((r) => (
                <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                  <span className="flex items-center gap-2"><Badge>{RATE_LEVEL_LABEL[r.scope]}</Badge>{label(r)}</span>
                  <span className="flex items-center gap-2">
                    <strong className={r.bps! > 5000 ? 'text-warning' : ''}>{formatBps(r.bps!)}</strong>
                    {r.scope !== 'global' && <RemoveOverride level={r.scope} target={r.scope_ref} name={label(r)} />}
                  </span>
                </li>
              ))}
            </ul>
          </CardContent>
        </Card>
        <RateForm
          tiers={tierList.filter((t) => !t.retired_at).map((t) => ({ id: t.id, label: `${formatINR(t.fee_paise)} fee` }))}
          brands={orgList.filter((o) => o.kind === 'brand').map((o) => ({ id: o.id, label: o.name }))}
          retailers={orgList.filter((o) => o.kind === 'franchisee').map((o) => ({ id: o.id, label: o.name }))}
          categories={categories}
        />
        <Card>
          <CardHeader>
            <CardTitle>Change log</CardTitle>
            <CardDescription>Every change, newest first. Settings are never edited — a change is a new line. Who changed what is in the audit log.</CardDescription>
          </CardHeader>
          <CardContent>
            <div className="overflow-x-auto">
              <table className="w-full min-w-[36rem] text-left text-sm">
                <thead className="text-muted-foreground"><tr><th className="py-1 pr-3 font-medium">When</th><th className="py-1 pr-3 font-medium">Level</th><th className="py-1 pr-3 font-medium">For</th><th className="py-1 pr-3 font-medium">Margin</th><th className="py-1 font-medium">Note</th></tr></thead>
                <tbody>
                  {all.map((r) => (
                    <tr key={r.id} className="border-t border-border">
                      <td className="py-1.5 pr-3 whitespace-nowrap">{when(r.set_at)}</td>
                      <td className="py-1.5 pr-3">{RATE_LEVEL_LABEL[r.scope]}</td>
                      <td className="py-1.5 pr-3">{label(r)}</td>
                      <td className="py-1.5 pr-3">{r.bps === null ? 'removed' : formatBps(r.bps)}</td>
                      <td className="py-1.5 text-muted-foreground">{r.note}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
