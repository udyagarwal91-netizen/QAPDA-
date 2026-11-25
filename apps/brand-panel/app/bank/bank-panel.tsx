'use client';
import { useEffect, useState, type FormEvent } from 'react';
import { checkAccountNumber, checkIfsc, setBankAccount } from '@qapda/auth';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Badge, Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';

interface Row { id: string; holder_name: string; account_number: string; ifsc: string; added_at: string; active_from: string }
const when = (iso: string) => new Date(iso).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' });

export function BankPanel({ orgId }: { orgId: string }) {
  const [rows, setRows] = useState<Row[]>([]);
  const [f, setF] = useState({ holder: '', account: '', confirm: '', ifsc: '', code: '' });
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });

  async function load() {
    const { data } = await browserSupabase().schema('identity').from('bank_accounts')
      .select('id, holder_name, account_number, ifsc, added_at, active_from').eq('org_id', orgId).order('active_from', { ascending: false });
    setRows((data ?? []) as Row[]);
  }
  useEffect(() => { void load(); }, []); // eslint-disable-line react-hooks/exhaustive-deps

  const now = Date.now();
  const current = rows.find((r) => Date.parse(r.active_from) <= now);
  const pending = rows.filter((r) => Date.parse(r.active_from) > now);

  async function submit(ev: FormEvent) {
    ev.preventDefault();
    setMsg(null);
    const a = checkAccountNumber(f.account);
    const i = checkIfsc(f.ifsc);
    if (!f.holder.trim()) return setMsg({ tone: 'danger', text: 'Account holder name is required' });
    if (!a.ok) return setMsg({ tone: 'danger', text: a.message });
    if (a.value !== f.confirm.replace(/[\s-]/g, '')) return setMsg({ tone: 'danger', text: 'The two account numbers do not match' });
    if (!i.ok) return setMsg({ tone: 'danger', text: i.message });
    setBusy(true);
    try {
      const sb = browserSupabase();
      // Fresh authenticator check, required for any bank change (PRD 23).
      const { data: factors } = await sb.auth.mfa.listFactors();
      const factor = factors?.totp.find((x) => x.status === 'verified');
      if (!factor) throw new Error('Set up your authenticator app first (log out and in again).');
      const v = await sb.auth.mfa.challengeAndVerify({ factorId: factor.id, code: f.code.trim() });
      if (v.error) throw new Error('Wrong authenticator code. Use the code your app shows now.');
      const starts = await setBankAccount(rpc(sb), orgId, f.holder, a.value, i.value);
      await load();
      setF({ holder: '', account: '', confirm: '', ifsc: '', code: '' });
      setMsg({ tone: 'success', text: `Saved. Payouts go to this account from ${when(starts)}.` });
    } catch (e) {
      setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong.' });
    } finally {
      setBusy(false);
    }
  }

  return (
    <>
      <Card>
        <CardHeader><CardTitle>Current payout account</CardTitle></CardHeader>
        <CardContent className="flex flex-col gap-2 text-sm">
          {current ? <p>{current.holder_name} · ****{current.account_number.slice(-4)} · {current.ifsc}</p> : <p className="text-muted-foreground">No account active yet.</p>}
          {pending.map((p) => (
            <p key={p.id} className="flex flex-wrap items-center gap-2">
              <Badge tone="warning">Starts {when(p.active_from)}</Badge> {p.holder_name} · ****{p.account_number.slice(-4)} · {p.ifsc}
            </p>
          ))}
        </CardContent>
      </Card>
      <Card>
        <CardHeader>
          <CardTitle>Add or change the account</CardTitle>
          <CardDescription>For safety you confirm with your authenticator app, and the new account starts 24 hours later.</CardDescription>
        </CardHeader>
        <CardContent>
          <form onSubmit={submit} className="flex flex-col gap-4">
            <Field label="Account holder name"><Input value={f.holder} onChange={set('holder')} /></Field>
            <div className="grid gap-4 sm:grid-cols-2">
              <Field label="Account number"><Input inputMode="numeric" value={f.account} onChange={set('account')} /></Field>
              <Field label="Account number again"><Input inputMode="numeric" value={f.confirm} onChange={set('confirm')} /></Field>
            </div>
            <Field label="IFSC" hint="11 characters, e.g. HDFC0001234"><Input value={f.ifsc} onChange={set('ifsc')} autoCapitalize="characters" /></Field>
            <Field label="Authenticator code"><Input inputMode="numeric" maxLength={6} value={f.code} onChange={(e) => setF({ ...f, code: e.target.value.replace(/\D/g, '') })} /></Field>
            {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
            <Button type="submit" disabled={busy || f.code.length !== 6}>{busy ? 'Saving…' : 'Save bank details'}</Button>
          </form>
        </CardContent>
      </Card>
    </>
  );
}
