'use client';
import { useRouter } from 'next/navigation';
import { useState, type FormEvent } from 'react';
import { rpc } from '@qapda/auth-ui';
import { decideTerms, setPriceRule, setTerritory, stopPriceRule, TERRITORY_RADIUS_M, type PriceRule } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button, Field, Input, Notice } from '@qapda/ui';

const c = () => rpc(browserSupabase());
function useMsg() { const [m, setM] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null); return [m, setM] as const; }

export function PriceRuleForm({ brands }: { brands: Array<{ id: string; name: string }> }) {
  const router = useRouter();
  const [f, setF] = useState({ name: '', scope: 'all' as PriceRule['scope'], ref: '', pct: '10', starts: '', ends: '' });
  const [m, setM] = useMsg();
  async function save(ev: FormEvent) {
    ev.preventDefault();
    try {
      await setPriceRule(c(), f.name, f.scope, f.ref, Math.round(Number(f.pct) * 100), f.starts ? new Date(f.starts).toISOString() : null, f.ends ? new Date(f.ends).toISOString() : null);
      setM({ tone: 'success', text: 'Offer saved. Shops and customers see the new price when it starts.' }); router.refresh();
    } catch (e) { setM({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <form onSubmit={save} className="grid gap-3 sm:grid-cols-3">
      <Field label="Offer name"><Input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="Diwali week" /></Field>
      <Field label="Applies to">
        <select aria-label="Applies to" value={f.scope} onChange={(e) => setF({ ...f, scope: e.target.value as PriceRule['scope'], ref: '' })} className="h-10 rounded-md border border-border bg-background px-3 text-sm">
          <option value="all">All brand goods</option><option value="category">A category</option><option value="brand">A brand</option>
        </select>
      </Field>
      {f.scope === 'brand' ? (
        <Field label="Brand"><select aria-label="Brand" value={f.ref} onChange={(e) => setF({ ...f, ref: e.target.value })} className="h-10 rounded-md border border-border bg-background px-3 text-sm">
          <option value="">Choose…</option>{brands.map((b) => <option key={b.id} value={b.id}>{b.name}</option>)}</select></Field>
      ) : f.scope === 'category' ? <Field label="Category"><Input value={f.ref} onChange={(e) => setF({ ...f, ref: e.target.value })} placeholder="e.g. Innerwear" /></Field> : <div />}
      <Field label="Discount off MRP (%)"><Input inputMode="decimal" value={f.pct} onChange={(e) => setF({ ...f, pct: e.target.value })} /></Field>
      <Field label="Starts (optional)"><Input type="datetime-local" value={f.starts} onChange={(e) => setF({ ...f, starts: e.target.value })} /></Field>
      <Field label="Ends (optional)"><Input type="datetime-local" value={f.ends} onChange={(e) => setF({ ...f, ends: e.target.value })} /></Field>
      <div className="sm:col-span-3 flex items-center gap-3"><Button type="submit">Save offer</Button>{m && <Notice tone={m.tone}>{m.text}</Notice>}</div>
    </form>
  );
}

export function StopRule({ id }: { id: string }) {
  const router = useRouter();
  return <Button size="sm" variant="outline" onClick={() => void stopPriceRule(c(), id).then(() => router.refresh())}>Stop</Button>;
}

export function TerritoryForm({ shops }: { shops: Array<{ id: string; name: string }> }) {
  const router = useRouter();
  const [f, setF] = useState({ shop: '', lat: '', lng: '', type: 'metro' as 'metro' | 'tier2' | 'tier3', radius: String(TERRITORY_RADIUS_M.metro) });
  const [m, setM] = useMsg();
  async function save(ev: FormEvent) {
    ev.preventDefault();
    try { await setTerritory(c(), f.shop, Number(f.lat), Number(f.lng), Number(f.radius), f.type); setM({ tone: 'success', text: 'Territory saved.' }); router.refresh(); }
    catch (e) { setM({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <form onSubmit={save} className="grid gap-3 sm:grid-cols-3">
      <Field label="Shop"><select aria-label="Shop" value={f.shop} onChange={(e) => setF({ ...f, shop: e.target.value })} className="h-10 rounded-md border border-border bg-background px-3 text-sm">
        <option value="">Choose…</option>{shops.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></Field>
      <Field label="Centre latitude"><Input inputMode="decimal" value={f.lat} onChange={(e) => setF({ ...f, lat: e.target.value })} placeholder="12.9716" /></Field>
      <Field label="Centre longitude"><Input inputMode="decimal" value={f.lng} onChange={(e) => setF({ ...f, lng: e.target.value })} placeholder="77.5946" /></Field>
      <Field label="City type"><select aria-label="City type" value={f.type} onChange={(e) => { const t = e.target.value as 'metro' | 'tier2' | 'tier3'; setF({ ...f, type: t, radius: String(TERRITORY_RADIUS_M[t]) }); }} className="h-10 rounded-md border border-border bg-background px-3 text-sm">
        <option value="metro">Metro (2 km)</option><option value="tier2">Tier 2 (3 km)</option><option value="tier3">Tier 3 (5 km)</option></select></Field>
      <Field label="Radius (m)"><Input inputMode="numeric" value={f.radius} onChange={(e) => setF({ ...f, radius: e.target.value })} /></Field>
      <div className="flex items-end gap-3"><Button type="submit">Save territory</Button></div>
      {m && <div className="sm:col-span-3"><Notice tone={m.tone}>{m.text}</Notice></div>}
    </form>
  );
}

export function DecideTerms({ id, asked }: { id: string; asked: number }) {
  const router = useRouter();
  const [counter, setCounter] = useState(String(asked / 100));
  const [note, setNote] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const go = (d: 'accept' | 'counter' | 'reject') => decideTerms(c(), id, d, d === 'counter' ? Math.round(Number(counter) * 100) : null, note).then(() => router.refresh()).catch((e: Error) => setErr(e.message));
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button size="sm" onClick={() => void go('accept')}>Accept</Button>
      <Input aria-label="Counter-offer %" value={counter} onChange={(e) => setCounter(e.target.value)} className="h-9 w-20" />
      <Button size="sm" variant="outline" onClick={() => void go('counter')}>Counter</Button>
      <Input aria-label="Note" placeholder="Note (needed to reject)" value={note} onChange={(e) => setNote(e.target.value)} className="h-9 w-56" />
      <Button size="sm" variant="ghost" disabled={!note.trim()} onClick={() => void go('reject')}>Reject</Button>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}
