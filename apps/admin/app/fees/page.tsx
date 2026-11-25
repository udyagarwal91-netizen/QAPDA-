import { formatINR } from '@qapda/ledger';
import { FEE_SWITCHES, type BankAccount } from '@qapda/orders';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../lib/shell';
import { BankForm, ClaimActions } from './fee-actions';

export const dynamic = 'force-dynamic';

interface Claim { id: string; org_id: string; kind: string; amount_paise: number; utr: string; paid_on: string; claimed_at: string;
  status: string; note: string | null; decided_at: string | null; fee_tiers: { fee_paise: number } | null }

export default async function Fees() {
  const s = await staffSession('/fees');
  if (!(await screenOn(FEE_SWITCHES.feePayment))) return <AdminShell s={s} active="/fees"><SwitchedOff name="Fee payments" /></AdminShell>;
  const sb = await serverSupabase();
  const [{ data: claims }, { data: setting }] = await Promise.all([
    sb.schema('franchise').from('fee_claims').select('id, org_id, kind, amount_paise, utr, paid_on, claimed_at, status, note, decided_at, fee_tiers(fee_paise)').order('claimed_at', { ascending: false }).limit(100),
    sb.schema('config').from('settings').select('value').eq('key', 'qapda_bank_account').maybeSingle<{ value: BankAccount }>(),
  ]);
  const all = (claims ?? []) as unknown as Claim[];
  const orgIds = [...new Set(all.map((c) => c.org_id))];
  const { data: orgs } = orgIds.length ? await sb.schema('identity').from('organisations').select('id, name').in('id', orgIds) : { data: [] };
  const name = new Map(((orgs ?? []) as Array<{ id: string; name: string }>).map((o) => [o.id, o.name]));
  const waiting = all.filter((c) => c.status === 'submitted').reverse();
  const decided = all.filter((c) => c.status !== 'submitted');
  return (
    <AdminShell s={s} active="/fees">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Fee payments</h1>
          <p className="mt-1 text-muted-foreground">Franchisees pay the fee by bank transfer and enter the bank reference (UTR). Find it in QAPDA’s bank statement, then confirm. Confirming unlocks goods worth 2 × the fee and posts the fee to the ledger.</p>
        </div>
        <Card>
          <CardHeader><CardTitle>{waiting.length ? `${waiting.length} waiting` : 'Nothing waiting'}</CardTitle><CardDescription>Oldest first. Check amount, UTR and date against the bank statement.</CardDescription></CardHeader>
          {waiting.length > 0 && (
            <CardContent>
              <ul className="divide-y divide-border rounded-md border border-border">
                {waiting.map((c) => (
                  <li key={c.id} className="flex flex-col gap-3 p-3 text-sm">
                    <div className="flex flex-wrap items-center justify-between gap-2">
                      <span className="font-medium">{name.get(c.org_id) ?? 'Franchisee'} <Badge tone="info">{c.kind === 'join' ? 'Joining' : 'Upgrade'}</Badge></span>
                      <span className="text-lg font-semibold">{formatINR(c.amount_paise)}</span>
                    </div>
                    <p className="text-muted-foreground">UTR <span className="font-mono text-foreground">{c.utr}</span> · paid on {new Date(c.paid_on).toLocaleDateString('en-IN', { dateStyle: 'medium' })} · tier {c.fee_tiers ? formatINR(c.fee_tiers.fee_paise) : '—'} · reported {when(c.claimed_at)}</p>
                    <ClaimActions claimId={c.id} amount={formatINR(c.amount_paise)} utr={c.utr} />
                  </li>
                ))}
              </ul>
            </CardContent>
          )}
        </Card>
        <BankForm current={setting?.value ?? null} />
        {decided.length > 0 && (
          <Card>
            <CardHeader><CardTitle>Decided</CardTitle></CardHeader>
            <CardContent>
              <ul className="space-y-1 text-sm">
                {decided.map((c) => (
                  <li key={c.id}>{when(c.decided_at)} · {name.get(c.org_id)} · {formatINR(c.amount_paise)} · UTR <span className="font-mono">{c.utr}</span> ·{' '}
                    <Badge tone={c.status === 'confirmed' ? 'success' : 'danger'}>{c.status}</Badge>{c.note ? ` — ${c.note}` : ''}</li>
                ))}
              </ul>
            </CardContent>
          </Card>
        )}
      </div>
    </AdminShell>
  );
}
