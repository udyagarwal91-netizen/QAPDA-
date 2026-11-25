'use client';
import { useState, type FormEvent } from 'react';
import { rpc } from '@qapda/auth-ui';
import { formatINR, rupees } from '@qapda/ledger';
import { addFeeTier, checkTierFee, retireFeeTier, tierLimit, type FeeTier } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';

export function AddTier({ existing }: { existing: FeeTier[] }) {
  const [fee, setFee] = useState('');
  const [msg, setMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const clean = fee.trim().replace(/,/g, '').replace(/^₹\s*/, '');
  const paise = /^\d+$/.test(clean) ? rupees(Number(clean)) : null;
  async function submit(ev: FormEvent) {
    ev.preventDefault();
    if (paise === null) return setMsg('Enter the fee in whole rupees, e.g. 200000');
    const c = checkTierFee(paise, existing);
    if (!c.ok) return setMsg(c.message);
    setBusy(true);
    try { await addFeeTier(rpc(browserSupabase()), paise); window.location.reload(); }
    catch (e) { setMsg(e instanceof Error ? e.message : 'Something went wrong.'); setBusy(false); }
  }
  return (
    <Card>
      <CardHeader><CardTitle>Add a tier</CardTitle></CardHeader>
      <CardContent>
        <form onSubmit={submit} className="flex flex-col gap-4">
          <Field label="Fee in rupees" hint={paise ? `Limit: ${formatINR(tierLimit(paise))} of goods at MRP` : 'From ₹10,000 to ₹10,00,000'}>
            <Input inputMode="numeric" value={fee} onChange={(e) => setFee(e.target.value)} placeholder="200000" />
          </Field>
          {msg && <Notice tone="danger">{msg}</Notice>}
          <div><Button type="submit" disabled={busy}>Add tier</Button></div>
        </form>
      </CardContent>
    </Card>
  );
}

export function RetireTier({ id, label }: { id: string; label: string }) {
  const [busy, setBusy] = useState(false);
  return (
    <Button size="sm" variant="ghost" disabled={busy} onClick={async () => {
      if (!confirm(`Retire the ${label} tier? New franchisees will not be offered it; existing ones keep it.`)) return;
      setBusy(true);
      try { await retireFeeTier(rpc(browserSupabase()), id); window.location.reload(); }
      catch (e) { alert(e instanceof Error ? e.message : 'Something went wrong.'); setBusy(false); }
    }}>Retire</Button>
  );
}
