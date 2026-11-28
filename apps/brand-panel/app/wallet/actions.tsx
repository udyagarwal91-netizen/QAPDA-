'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { AD_PLACE_LABEL, AI_LABEL, aiRun, costBefore, recharge, rechargeProblem, sendCampaign, startAd, stopAd, testPay, type AdPlace, type AiAction, type AiResult, type Wallet } from '@qapda/engage';
import { formatINR } from '@qapda/ledger';
import { payWithRazorpay, type FunctionsClient } from '@qapda/payments';
import { browserSupabase } from '@qapda/supabase';
import { Button, Field, Input, Notice, Select } from '@qapda/ui';

type Msg = { tone: 'success' | 'danger' | 'warning'; text: string } | null;
const err = (e: unknown) => (e instanceof Error ? e.message : 'Something went wrong');

export function Recharge({ orgId }: { orgId: string }) {
  const router = useRouter();
  const [amt, setAmt] = useState('1000');
  const [paying, setPaying] = useState<{ id: string; test: boolean; amount: number } | null>(null);
  const [msg, setMsg] = useState<Msg>(null);
  const [busy, setBusy] = useState(false);
  const problem = rechargeProblem(amt);
  async function start() {
    setBusy(true); setMsg(null);
    try { const r = await recharge(rpc(browserSupabase()), orgId, Number(amt) * 100, 'upi'); setPaying({ id: r.payment.id, test: r.payment.test_mode, amount: Number(amt) * 100 }); }
    catch (e) { setMsg({ tone: 'danger', text: err(e) }); } finally { setBusy(false); }
  }
  async function decide(paid: boolean) {
    if (!paying) return;
    setBusy(true);
    try { await testPay(rpc(browserSupabase()), paying.id, paid);
      setMsg(paid ? { tone: 'success', text: `${formatINR(paying.amount)} added to your wallet.` } : { tone: 'danger', text: 'Payment failed — nothing was charged.' });
      setPaying(null); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: err(e) }); } finally { setBusy(false); }
  }
  if (paying) return (
    <div className="flex flex-col gap-2">
      <p className="text-lg font-semibold">Pay {formatINR(paying.amount)}</p>
      {paying.test ? (<>
        <Notice tone="warning">TEST PAYMENT GATEWAY — no real money. The live app opens Razorpay here.</Notice>
        <div className="flex flex-wrap gap-2"><Button disabled={busy} onClick={() => void decide(true)}>Pay (test)</Button>
          <Button variant="outline" disabled={busy} onClick={() => void decide(false)}>Payment fails (test)</Button></div>
      </>) : <div><Button disabled={busy} onClick={() => { setBusy(true); setMsg(null);
          void payWithRazorpay(browserSupabase() as unknown as FunctionsClient, paying.id, 'Wallet recharge').then((r) => { if (r.ok) { setMsg({ tone: 'success', text: `${formatINR(paying.amount)} added to your wallet.` }); setPaying(null); router.refresh(); } else setMsg({ tone: 'danger', text: r.message }); })
            .catch((e: Error) => setMsg({ tone: 'danger', text: e.message })).finally(() => setBusy(false)); }}>Pay with Razorpay</Button></div>}
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
  return (
    <div className="flex flex-col gap-2">
      <Field label="Recharge amount (₹)" error={amt && problem ? problem : null}><Input inputMode="numeric" value={amt} onChange={(e) => setAmt(e.target.value.replace(/\D/g, ''))} /></Field>
      <div><Button disabled={busy || !!problem} onClick={() => void start()}>Recharge</Button></div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

export function AiTool({ orgId, products, wallet }: { orgId: string; products: Array<{ id: string; name: string; base_code: string }>; wallet: Wallet }) {
  const router = useRouter();
  const [product, setProduct] = useState(products[0]?.id ?? '');
  const [action, setAction] = useState<AiAction>('ai_description');
  const [out, setOut] = useState<AiResult | null>(null);
  const [msg, setMsg] = useState<Msg>(null);
  const [busy, setBusy] = useState(false);
  const c = costBefore(wallet, action);
  if (!products.length) return <p className="text-sm text-muted-foreground">Add a product first.</p>;
  async function run() {
    if (!window.confirm(`${AI_LABEL[action]} costs ${formatINR(c.cost)}. Your wallet will have ${formatINR(c.after)} left. Go ahead?`)) return;
    setBusy(true); setMsg(null); setOut(null);
    try { const r = await aiRun(rpc(browserSupabase()), orgId, product, action); setOut(r);
      setMsg(r.status === 'done' ? { tone: 'success', text: `Done — ${formatINR(r.cost_paise)} used.` } : { tone: 'warning', text: r.result.note ?? 'Not done — refunded.' }); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: err(e) }); } finally { setBusy(false); }
  }
  return (
    <div className="flex flex-col gap-3">
      <Field label="Product"><Select value={product} onChange={(e) => setProduct(e.target.value)}>{products.map((p) => <option key={p.id} value={p.id}>{p.name} ({p.base_code})</option>)}</Select></Field>
      <Field label="Action"><Select value={action} onChange={(e) => setAction(e.target.value as AiAction)}>
        {(Object.keys(AI_LABEL) as AiAction[]).map((a) => <option key={a} value={a}>{AI_LABEL[a]} — {formatINR(wallet.rates[a])}</option>)}</Select></Field>
      <p className="text-sm">Costs <b>{formatINR(c.cost)}</b> · you have {formatINR(wallet.balance_paise)}</p>
      <div><Button disabled={busy || !c.enough} onClick={() => void run()}>{c.enough ? 'Run' : 'Not enough credits — recharge first'}</Button></div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {out?.status === 'done' && (
        <div className="flex flex-col gap-1 rounded-md border border-border p-3 text-sm">
          {out.result.title && <p className="font-semibold">{out.result.title}</p>}
          {out.result.description && <p>{out.result.description}</p>}
          {out.result.bullets && <ul className="list-disc pl-5">{out.result.bullets.map((b) => <li key={b}>{b}</li>)}</ul>}
          {out.result.colours !== undefined && <p>Colours: {(out.result.colours ?? []).join(', ') || '—'} · Category: {out.result.category ?? '—'}</p>}
          {out.result.note && <p className="text-muted-foreground">{out.result.note}</p>}
          <p className="text-muted-foreground">Copy what you like into the product's listing.</p>
        </div>
      )}
    </div>
  );
}

export function Campaign({ orgId, rate }: { orgId: string; rate: number }) {
  const router = useRouter();
  const [text, setText] = useState('');
  const [aud, setAud] = useState<'shops' | 'customers'>('shops');
  const [msg, setMsg] = useState<Msg>(null);
  const [busy, setBusy] = useState(false);
  async function send() {
    if (!window.confirm(`Each message costs ${formatINR(rate)}; the total is charged from your wallet when it is sent. Send to all ${aud}?`)) return;
    setBusy(true); setMsg(null);
    try { const r = await sendCampaign(rpc(browserSupabase()), orgId, aud, text);
      setMsg({ tone: 'success', text: `Queued for ${r.recipients} ${aud} · ${formatINR(r.cost_paise)} used.` }); setText(''); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: err(e) }); } finally { setBusy(false); }
  }
  return (
    <div className="flex flex-col gap-3">
      <Field label="Send to"><Select value={aud} onChange={(e) => setAud(e.target.value as 'shops' | 'customers')}>
        <option value="shops">QAPDA shops (franchisees)</option><option value="customers">Customers of QAPDA shops</option></Select></Field>
      <Field label="Message" hint={`${formatINR(rate)} per message`}><Input value={text} maxLength={1000} onChange={(e) => setText(e.target.value)} placeholder="New range is in — order a refill today" /></Field>
      <div><Button disabled={busy || text.trim().length < 5} onClick={() => void send()}>Send campaign</Button></div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

export function Sponsor({ orgId, products, rate, wallet }: { orgId: string; products: Array<{ id: string; name: string; base_code: string }>; rate: number; wallet: number }) {
  const router = useRouter();
  const [product, setProduct] = useState(products[0]?.id ?? '');
  const [place, setPlace] = useState<AdPlace>('both');
  const [days, setDays] = useState('7');
  const [msg, setMsg] = useState<Msg>(null);
  const [busy, setBusy] = useState(false);
  const d = Math.min(60, Math.max(1, Number(days) || 0));
  if (!products.length) return <p className="text-sm text-muted-foreground">Make a product live first.</p>;
  async function go() {
    if (!window.confirm(`${formatINR(rate)} per day for ${d} days (up to ${formatINR(rate * d)}). Today is charged now as a full day (start early in the day for full value); each later day is charged just after midnight. Stop any time — days not started are not charged.`)) return;
    setBusy(true); setMsg(null);
    try { await startAd(rpc(browserSupabase()), orgId, product, place, d); setMsg({ tone: 'success', text: 'Your product is now shown first.' }); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: err(e) }); } finally { setBusy(false); }
  }
  return (
    <div className="flex flex-col gap-3">
      <Field label="Product"><Select value={product} onChange={(e) => setProduct(e.target.value)}>{products.map((p) => <option key={p.id} value={p.id}>{p.name} ({p.base_code})</option>)}</Select></Field>
      <Field label="Where"><Select value={place} onChange={(e) => setPlace(e.target.value as AdPlace)}>{(Object.keys(AD_PLACE_LABEL) as AdPlace[]).map((k) => <option key={k} value={k}>{AD_PLACE_LABEL[k]}</option>)}</Select></Field>
      <Field label="Days (1–60)"><Input inputMode="numeric" value={days} onChange={(e) => setDays(e.target.value.replace(/\D/g, ''))} /></Field>
      <p className="text-sm">{formatINR(rate)} per day · up to <b>{formatINR(rate * d)}</b> · you have {formatINR(wallet)}</p>
      <div><Button disabled={busy || wallet < rate} onClick={() => void go()}>{wallet < rate ? 'Not enough credits — recharge first' : 'Start sponsored placement'}</Button></div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

export function StopAd({ id }: { id: string }) {
  const router = useRouter();
  return <Button size="sm" variant="outline" onClick={() => { if (window.confirm('Stop this placement? It keeps showing until midnight (today is paid); later days are not charged.')) void stopAd(rpc(browserSupabase()), id).then(() => router.refresh()); }}>Stop</Button>;
}
