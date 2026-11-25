'use client';
import { useState, type FormEvent } from 'react';
import { checkAccountNumber, checkIfsc } from '@qapda/auth';
import { rpc } from '@qapda/auth-ui';
import { confirmFeeClaim, rejectFeeClaim, setBankSetting, type BankAccount } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';

export function ClaimActions({ claimId, amount, utr }: { claimId: string; amount: string; utr: string }) {
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  async function act(kind: 'confirm' | 'reject') {
    if (kind === 'reject' && !note.trim()) return setMsg('Write the reason; the shop owner sees it.');
    if (kind === 'confirm' && !confirm(`Confirm ${amount} with UTR ${utr} is in QAPDA's bank statement? This posts the fee to the ledger and cannot be edited.`)) return;
    setBusy(true); setMsg(null);
    try {
      const c = rpc(browserSupabase());
      if (kind === 'confirm') await confirmFeeClaim(c, claimId, note.trim() || 'Seen in bank statement');
      else await rejectFeeClaim(c, claimId, note.trim());
      window.location.reload();
    } catch (e) { setMsg(e instanceof Error ? e.message : 'Something went wrong'); setBusy(false); }
  }
  return (
    <div className="flex flex-col gap-2">
      <div className="grid gap-2 sm:grid-cols-[1fr_auto_auto]">
        <Input aria-label="Note" placeholder="Note (required to reject)" value={note} onChange={(e) => setNote(e.target.value)} />
        <Button size="sm" disabled={busy} onClick={() => act('confirm')}>Confirm — money received</Button>
        <Button size="sm" variant="outline" disabled={busy} onClick={() => act('reject')}>Reject</Button>
      </div>
      {msg && <Notice tone="danger">{msg}</Notice>}
    </div>
  );
}

export function BankForm({ current }: { current: BankAccount | null }) {
  const [f, setF] = useState<BankAccount>(current ?? { account_name: '', account_number: '', ifsc: '', bank: '', upi: '' });
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const set = (k: keyof BankAccount) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });
  async function save(ev: FormEvent) {
    ev.preventDefault();
    const a = checkAccountNumber(f.account_number); const i = checkIfsc(f.ifsc);
    if (!f.account_name.trim()) return setMsg({ tone: 'danger', text: 'Account name is required' });
    if (!a.ok) return setMsg({ tone: 'danger', text: a.message });
    if (!i.ok) return setMsg({ tone: 'danger', text: i.message });
    try {
      await setBankSetting(rpc(browserSupabase()), { ...f, account_name: f.account_name.trim(), account_number: a.value, ifsc: i.value });
      setMsg({ tone: 'success', text: 'Saved. Franchisees now see these details when paying the fee.' });
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <Card>
      <CardHeader><CardTitle>QAPDA bank account for fees</CardTitle><CardDescription>Shown to franchisees on the payment screen. Every change is in the audit log.</CardDescription></CardHeader>
      <CardContent>
        <form onSubmit={save} className="grid gap-4 sm:grid-cols-2">
          <Field label="Account name"><Input value={f.account_name} onChange={set('account_name')} /></Field>
          <Field label="Bank"><Input value={f.bank ?? ''} onChange={set('bank')} /></Field>
          <Field label="Account number"><Input inputMode="numeric" value={f.account_number} onChange={set('account_number')} /></Field>
          <Field label="IFSC"><Input value={f.ifsc} onChange={set('ifsc')} /></Field>
          <Field label="UPI ID (optional)"><Input value={f.upi ?? ''} onChange={set('upi')} /></Field>
          <div className="flex items-end"><Button type="submit">Save bank details</Button></div>
          {msg && <div className="sm:col-span-2"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
        </form>
      </CardContent>
    </Card>
  );
}
