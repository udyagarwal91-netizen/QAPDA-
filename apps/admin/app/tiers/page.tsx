import { ADMIN_SWITCHES } from '@qapda/catalog';
import { formatINR } from '@qapda/ledger';
import type { FeeTier } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff } from '../../lib/shell';
import { AddTier, RetireTier } from './tier-actions';

export const dynamic = 'force-dynamic';

export default async function Tiers() {
  const s = await staffSession('/tiers');
  if (!(await screenOn(ADMIN_SWITCHES.tiers))) return <AdminShell s={s} active="/tiers"><SwitchedOff name="Fee tiers" /></AdminShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('franchise').from('fee_tiers').select('id, fee_paise, limit_paise, retired_at').order('fee_paise');
  const tiers = (data ?? []) as FeeTier[];
  return (
    <AdminShell s={s} active="/tiers">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Fee tiers</h1>
          <p className="mt-1 text-muted-foreground">The franchisee fee and the goods it buys at MRP (PRD 18.1). The limit is always exactly 2 × the fee.</p>
        </div>
        <Card>
          <CardHeader>
            <CardTitle>Tiers</CardTitle>
            <CardDescription>A retired tier is no longer offered to new franchisees; existing ones keep it.</CardDescription>
          </CardHeader>
          <CardContent>
            <ul className="divide-y divide-border rounded-md border border-border">
              {tiers.map((t) => (
                <li key={t.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                  <span><strong>{formatINR(t.fee_paise)}</strong> fee → {formatINR(t.limit_paise)} of goods at MRP</span>
                  {t.retired_at ? <Badge>Retired</Badge> : <RetireTier id={t.id} label={formatINR(t.fee_paise)} />}
                </li>
              ))}
            </ul>
          </CardContent>
        </Card>
        <AddTier existing={tiers} />
      </div>
    </AdminShell>
  );
}
