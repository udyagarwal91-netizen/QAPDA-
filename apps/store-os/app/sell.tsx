/**
 * POS — sell at the counter (PRD 19.3). Scan each piece → it rings up at QAPDA's price (the shop cannot change or
 * discount it) → optional customer mobile → cash, UPI or card → GST invoice. UPI and card go through the payment
 * gateway: the bill completes only when the gateway confirms the money. In QA the gateway is a test stand-in.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Platform, View } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { cancelSale, createSale, PAY_LABEL, ringUp, testPaymentDecision, type PayMethod, type RingUp, type SaleResult } from '@qapda/pos';
import { parseScan } from '@qapda/inventory-qr';
import { Scanner } from '../src/scanner';
import { loadSession, type ShopSession } from '../src/session';
import { rpc } from '../src/supabase';
import { Brand, Button, Card, Field, Notice, P, Screen } from '../src/ui';

type Line = Extract<RingUp, { ok: true }> & { qty: number };

export default function Sell() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [lines, setLines] = useState<Line[]>([]);
  const [phone, setPhone] = useState('');
  const [msg, setMsg] = useState<{ tone: 'danger' | 'warning' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [waiting, setWaiting] = useState<SaleResult | null>(null);
  useFocusEffect(useCallback(() => { loadSession().then(setS).catch(() => setS(null)); }, []));

  if (s === null) return <Redirect href="/login?next=/sell" />;
  if (s === undefined) return <Screen><Brand subtitle="Sell" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/sell" />;
  const shop = s.shop;
  if (!shop || shop.status !== 'approved' || !['franchisee_owner', 'cashier'].includes(shop.role) || !s.posOn) {
    return <Screen><Brand subtitle="Sell" /><Card title="Not open"><P muted>The POS is not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const total = lines.reduce((a, l) => a + l.price_paise * l.qty, 0);
  const count = lines.reduce((a, l) => a + l.qty, 0);
  const fail = (e: unknown) => setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' });

  async function onScan(text: string) {
    setMsg(null);
    const parsed = parseScan(text);
    if (parsed?.type === 'box') { setMsg({ tone: 'danger', text: 'That is a box label. Scan the piece.' }); return; }
    // A brand piece (QR sticker) or one of the shop's own products (its label code or barcode).
    const code = parsed?.serial ?? text.trim().toUpperCase().replace(/\s/g, '');
    if (!code) return;
    const same = lines.find((l) => l.serial === code || l.code === code);
    if (same?.kind === 'piece') { setMsg({ tone: 'warning', text: `${code} is already in this bill.` }); return; }
    if (same && same.kind === 'own') {
      if (same.qty >= (same.stock ?? 0)) { setMsg({ tone: 'danger', text: `${same.label}: only ${same.stock} in stock` }); return; }
      setLines((ls) => ls.map((l) => (l === same ? { ...l, qty: l.qty + 1 } : l)));
      setMsg({ tone: 'success', text: `${same.label} × ${same.qty + 1}` });
      return;
    }
    try {
      const r = await ringUp(rpc(), shop!.org_id, code);
      if (!r.ok) { setMsg({ tone: 'danger', text: r.reason }); return; }
      setLines((ls) => [...ls, { ...r, qty: 1 }]);
      setMsg({ tone: 'success', text: `${r.label} — ${formatINR(r.price_paise)}` });
    } catch (e) { fail(e); }
  }

  async function pay(method: PayMethod) {
    if (method === 'cash' && Platform.OS === 'web' && !window.confirm(`Collect ${formatINR(total)} in cash?`)) return;
    setBusy(true); setMsg(null);
    try {
      const r = await createSale(rpc(), shop!.org_id, lines.flatMap((l) => Array<string>(l.qty).fill(l.serial)), method, phone.trim() || undefined);
      if (r.status === 'completed') router.replace(`/invoice/${r.sale}`);
      else setWaiting(r);
    } catch (e) { fail(e); } finally { setBusy(false); }
  }

  async function decide(paid: boolean) {
    if (!waiting?.payment) return;
    setBusy(true); setMsg(null);
    try {
      await testPaymentDecision(rpc(), waiting.payment.id, paid);
      if (paid) router.replace(`/invoice/${waiting.sale}`);
      else setMsg({ tone: 'danger', text: 'The payment failed. Try again with another method, or cancel the bill.' });
    } catch (e) { fail(e); } finally { setBusy(false); }
  }

  async function giveUp() {
    if (!waiting) return;
    setBusy(true);
    try { await cancelSale(rpc(), waiting.sale); setWaiting(null); setMsg({ tone: 'warning', text: 'Bill cancelled. The pieces are still in the cart — choose another way to pay.' }); }
    catch (e) { fail(e); } finally { setBusy(false); }
  }

  if (waiting?.payment) {
    const p = waiting.payment;
    return (
      <Screen>
        <Brand subtitle="Sell" />
        <Card title={`Waiting for ${PAY_LABEL[p.method]} payment`} tone="accent">
          <P size={32} bold>{formatINR(waiting.total_paise)}</P>
          <P muted>The money goes to QAPDA's account and is paid to you weekly, less the gateway fee. The bill completes when the payment gateway confirms it.</P>
          {p.test_mode ? (
            <>
              <Notice tone="warning">TEST PAYMENT GATEWAY — no real money. In the live app the customer pays on the Razorpay screen or by scanning the QAPDA UPI QR.</Notice>
              <Button title="Customer paid (test)" busy={busy} onPress={() => void decide(true)} />
              <Button title="Payment failed (test)" variant="outline" disabled={busy} onPress={() => void decide(false)} />
            </>
          ) : <P>Waiting for Razorpay… (order {p.gateway_order_id})</P>}
          <Button title="Cancel this bill" variant="ghost" disabled={busy} onPress={() => void giveUp()} />
        </Card>
        {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      </Screen>
    );
  }

  return (
    <Screen>
      <Brand subtitle="Sell" />
      <Card title="Scan each piece">
        <P muted>Every brand piece sold must be scanned; its price is QAPDA's and cannot be changed. Your own products ring up at your price.</P>
        <Scanner label="Piece or product code" onScan={(t) => void onScan(t)} />
      </Card>
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      <Card title={count ? `Bill — ${count} piece${count > 1 ? 's' : ''}` : 'Bill is empty'}>
        {lines.map((l) => (
          <View key={l.serial} style={{ flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
            <View style={{ flex: 1 }}><P>{l.label}{l.qty > 1 ? ` × ${l.qty}` : ''}</P><P muted size={13}>{l.kind === 'own' ? `Your product · ${l.code}` : l.serial}</P></View>
            <P bold>{formatINR(l.price_paise * l.qty)}</P>
            <View style={{ width: 92 }}><Button title={l.qty > 1 ? 'Less' : 'Remove'} variant="ghost"
              onPress={() => setLines((ls) => ls.flatMap((x) => (x !== l ? [x] : x.qty > 1 ? [{ ...x, qty: x.qty - 1 }] : [])))} /></View>
          </View>
        ))}
        {lines.length ? <P size={26} bold>Total {formatINR(total)}</P> : null}
        {lines.length ? <P muted size={13}>Inclusive of GST.</P> : null}
      </Card>
      {lines.length ? (
        <Card title="Payment">
          <Field label="Customer mobile (optional)" keyboardType="phone-pad" maxLength={14} value={phone} onChangeText={setPhone} hint="Builds your customer list; the invoice can be sent on WhatsApp." />
          <Button title={`Cash ${formatINR(total)}`} busy={busy} onPress={() => void pay('cash')} />
          <Button title="UPI (QAPDA QR)" variant="outline" disabled={busy} onPress={() => void pay('upi')} />
          <Button title="Card" variant="outline" disabled={busy} onPress={() => void pay('card')} />
        </Card>
      ) : null}
      <Button title="Today's sales" variant="outline" onPress={() => router.push('/sales')} />
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
