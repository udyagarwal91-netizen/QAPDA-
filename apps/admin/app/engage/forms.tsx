'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { sendCampaign, setRates, type RateKey, type Rates } from '@qapda/engage';
import { browserSupabase } from '@qapda/supabase';
import { Button, Field, Input, Notice, Select } from '@qapda/ui';

type Msg = { tone: 'success' | 'danger'; text: string } | null;

export function RatesForm({ current, labels }: { current: Rates; labels: Record<RateKey, string> }) {
  const router = useRouter();
  const keys = Object.keys(labels) as RateKey[];
  const [v, setV] = useState<Record<string, string>>(Object.fromEntries(keys.map((k) => [k, ((current[k] ?? 0) / 100).toString()])));
  const [msg, setMsg] = useState<Msg>(null);
  async function save() {
    const r: Partial<Rates> = {};
    for (const k of keys) { const n = Number(v[k]); if (!Number.isFinite(n) || n < 0) return setMsg({ tone: 'danger', text: `Check “${labels[k]}”` }); r[k] = Math.round(n * 100); }
    try { await setRates(rpc(browserSupabase()), r); setMsg({ tone: 'success', text: 'Rate card saved.' }); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <div className="flex flex-col gap-3">
      <div className="grid gap-3 sm:grid-cols-2">
        {keys.map((k) => <Field key={k} label={`${labels[k]} (₹)`}><Input inputMode="decimal" value={v[k]} onChange={(e) => setV({ ...v, [k]: e.target.value })} /></Field>)}
      </div>
      <div><Button onClick={() => void save()}>Save rate card</Button></div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

export function CampaignForm() {
  const router = useRouter();
  const [aud, setAud] = useState<'shops' | 'customers'>('shops');
  const [text, setText] = useState('');
  const [msg, setMsg] = useState<Msg>(null);
  async function send() {
    if (!window.confirm(`Send to all ${aud}?`)) return;
    try { const r = await sendCampaign(rpc(browserSupabase()), null, aud, text); setMsg({ tone: 'success', text: `Queued for ${r.recipients} ${aud}.` }); setText(''); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <div className="flex flex-col gap-3">
      <Field label="Send to"><Select value={aud} onChange={(e) => setAud(e.target.value as 'shops' | 'customers')}><option value="shops">All QAPDA shops</option><option value="customers">All customers</option></Select></Field>
      <Field label="Message"><Input value={text} maxLength={1000} onChange={(e) => setText(e.target.value)} /></Field>
      <div><Button disabled={text.trim().length < 5} onClick={() => void send()}>Send campaign</Button></div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}
