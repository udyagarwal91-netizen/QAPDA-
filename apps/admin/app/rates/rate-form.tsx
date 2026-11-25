'use client';
import { useState, type FormEvent } from 'react';
import { checkRefillMargin, percentToBps, RATE_LEVEL_LABEL, setRefillMargin, type RateLevel } from '@qapda/catalog';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice, Select } from '@qapda/ui';

type Opt = { id: string; label: string };

export function RateForm({ tiers, brands, retailers, categories }: { tiers: Opt[]; brands: Opt[]; retailers: Opt[]; categories: string[] }) {
  const [level, setLevel] = useState<RateLevel>('global');
  const [target, setTarget] = useState('');
  const [pct, setPct] = useState('');
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const bps = percentToBps(pct);
  const check = bps === null ? null : checkRefillMargin(bps);
  const options: Record<Exclude<RateLevel, 'global' | 'category'>, Opt[]> = { tier: tiers, brand: brands, retailer: retailers };

  async function submit(ev: FormEvent) {
    ev.preventDefault();
    setMsg(null);
    if (bps === null) return setMsg({ tone: 'danger', text: 'Enter the margin as a percentage, e.g. 40 or 37.5' });
    if (check && !check.ok) return setMsg({ tone: 'danger', text: check.message });
    if (level !== 'global' && !target.trim()) return setMsg({ tone: 'danger', text: 'Choose who this margin is for' });
    if (!note.trim()) return setMsg({ tone: 'danger', text: 'Write a short reason (it is kept in the change log)' });
    if (check?.ok && check.warning && !confirm(`${check.warning}\n\nSet ${pct.replace(/%$/, '')}% anyway?`)) return;
    setBusy(true);
    try {
      await setRefillMargin(rpc(browserSupabase()), level, level === 'global' ? '' : target.trim(), bps, note.trim());
      window.location.reload();
    } catch (e) {
      setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong.' });
      setBusy(false);
    }
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>Set a margin</CardTitle>
        <CardDescription>Minimum 20%. Above 50%, QAPDA pays brands at the 50% cap the difference (your decision of 25 Nov 2026).</CardDescription>
      </CardHeader>
      <CardContent>
        <form onSubmit={submit} className="flex flex-col gap-4">
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Level">
              <Select value={level} onChange={(e) => { setLevel(e.target.value as RateLevel); setTarget(''); }}>
                {(['global', 'brand', 'category', 'tier', 'retailer'] as RateLevel[]).map((l) => <option key={l} value={l}>{RATE_LEVEL_LABEL[l]}</option>)}
              </Select>
            </Field>
            {level === 'category' ? (
              <Field label="Category" hint="e.g. Accessories, Innerwear">
                <Input list="categories" value={target} onChange={(e) => setTarget(e.target.value)} />
              </Field>
            ) : level !== 'global' ? (
              <Field label={RATE_LEVEL_LABEL[level]}>
                <Select value={target} onChange={(e) => setTarget(e.target.value)}>
                  <option value="">Choose…</option>
                  {options[level].map((o) => <option key={o.id} value={o.id}>{o.label}</option>)}
                </Select>
              </Field>
            ) : <div />}
          </div>
          <datalist id="categories">{categories.map((c) => <option key={c} value={c} />)}</datalist>
          <div className="grid gap-4 sm:grid-cols-[10rem_1fr]">
            <Field label="Margin %"><Input inputMode="decimal" value={pct} onChange={(e) => setPct(e.target.value)} placeholder="40" /></Field>
            <Field label="Reason"><Input value={note} onChange={(e) => setNote(e.target.value)} placeholder="e.g. Launch offer for this retailer" /></Field>
          </div>
          {check && check.ok && check.warning && <Notice tone="warning">{check.warning}</Notice>}
          {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
          <div><Button type="submit" disabled={busy}>{busy ? 'Saving…' : 'Save margin'}</Button></div>
        </form>
      </CardContent>
    </Card>
  );
}

export function RemoveOverride({ level, target, name }: { level: RateLevel; target: string; name: string }) {
  const [busy, setBusy] = useState(false);
  return (
    <Button size="sm" variant="ghost" disabled={busy} onClick={async () => {
      const reason = prompt(`Remove the ${RATE_LEVEL_LABEL[level].toLowerCase()} margin for ${name}? It falls back to the next level.\n\nReason:`);
      if (!reason?.trim()) return;
      setBusy(true);
      try { await setRefillMargin(rpc(browserSupabase()), level, target, null, reason.trim()); window.location.reload(); }
      catch (e) { alert(e instanceof Error ? e.message : 'Something went wrong.'); setBusy(false); }
    }}>Remove</Button>
  );
}
