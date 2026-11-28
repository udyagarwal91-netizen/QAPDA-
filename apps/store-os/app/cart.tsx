/**
 * Cart. First order: value at MRP must be 95%–105% of the limit (decision 0010). Refill (PRD 18.2, decision 0015): any
 * product, value at MRP within the free limit; the shop pays MRP − its refill margin per piece, by UPI / card through
 * the gateway or from its QAPDA balance. Brands pack only once paid.
 */
import { router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Image, View } from 'react-native';
import { payWithRazorpay, type FunctionsClient } from '@qapda/payments';
import { formatINR } from '@qapda/ledger';
import { cartTotal, cancelMyOrder, firstOrderCheck, placeFirstOrder, placeRefill, placeReplace, placeUpgrade, refillCheck, refillPay, refillPrices, refillRoom, refillSuggestions, type RefillSuggestion, replaceCredit, upgradeCheck,
  type RefillMethod, type RefillPrice, type RefillResult, type RefillRoom } from '@qapda/orders';
import { testPaymentDecision } from '@qapda/pos';
import { clearCart, readCart, writeCart, type StoredLine } from '../src/cart';
import { loadSession, type ShopSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen, useTheme } from '../src/ui';

export default function Cart() {
  const t = useTheme();
  const [lines, setLines] = useState<StoredLine[]>([]);
  const [s, setS] = useState<ShopSession | null>(null);
  const [room, setRoom] = useState<RefillRoom | null>(null);
  const [prices, setPrices] = useState<Record<string, RefillPrice>>({});
  const [waiting, setWaiting] = useState<RefillResult | null>(null);
  const [credit, setCredit] = useState(0);
  const [sug, setSug] = useState<RefillSuggestion[]>([]);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  useFocusEffect(useCallback(() => {
    void readCart().then((ls) => {
      setLines(ls);
      void loadSession().then((x) => {
        setS(x);
        if (x?.shop && x.hasOrder && x.refillOn) {
          void refillRoom(rpc(), x.shop.org_id).then(setRoom).catch(() => setRoom(null));
          void refillSuggestions(rpc(), x.shop.org_id).then(setSug).catch(() => setSug([]));
          if (x.returnsOn) void replaceCredit(rpc(), x.shop.org_id).then(setCredit).catch(() => setCredit(0));
          const skus = [...new Set(ls.flatMap((l) => l.contents.map((c) => c.sku_id)))];
          if (skus.length) void refillPrices(rpc(), x.shop.org_id, skus).then(setPrices).catch(() => setPrices({}));
        }
      });
    });
  }, []));

  const refill = !!s?.hasOrder;
  const save = async (next: StoredLine[]) => { setLines(next); await writeCart(next); };
  const total = cartTotal(lines);
  const limit = s?.fee?.limit_paise ?? 0;
  const first = firstOrderCheck(total, limit);
  const due = room?.upgrade_due_paise ?? 0;
  const rc = !room ? { ok: false, message: 'Loading your free limit…' } : due > 0 ? upgradeCheck(total, due, room.free_paise) : refillCheck(total, room.free_paise);
  const pay = refill ? refillPay(lines, prices) : null;
  const check = refill ? rc : first;
  const brands = [...new Set(lines.map((l) => l.unit.brand_name))];
  const cap = refill ? room?.free_paise ?? 0 : limit;
  const pct = cap ? Math.min(100, Math.round((total / cap) * 100)) : 0;
  const cartLines = () => lines.map((l) => ({ key: l.key, unit: l.unit, boxes: l.boxes, contents: l.contents }));
  const fail = (e: unknown) => setErr(e instanceof Error ? e.message : 'Something went wrong');

  async function placeFirst() {
    if (!s?.shop) return;
    setBusy(true); setErr(null);
    try { await placeFirstOrder(rpc(), s.shop.org_id, cartLines()); await clearCart(); router.replace('/orders?placed=1'); }
    catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function order(method: RefillMethod) {
    if (!s?.shop) return;
    setBusy(true); setErr(null);
    try {
      const r = await placeRefill(rpc(), s.shop.org_id, cartLines(), method);
      await clearCart();
      if (r.status === 'placed') router.replace('/orders?placed=1'); else setWaiting(r);
    } catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function upgrade() {
    if (!s?.shop) return;
    setBusy(true); setErr(null);
    try { await placeUpgrade(rpc(), s.shop.org_id, cartLines()); await clearCart(); router.replace('/orders?placed=1'); }
    catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function replace() {
    if (!s?.shop) return;
    setBusy(true); setErr(null);
    try { await placeReplace(rpc(), s.shop.org_id, cartLines()); await clearCart(); router.replace('/orders?placed=1'); }
    catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function decide(paid: boolean) {
    if (!waiting?.payment) return;
    setBusy(true); setErr(null);
    try {
      await testPaymentDecision(rpc(), waiting.payment.id, paid);
      if (paid) router.replace('/orders?placed=1'); else setErr('The payment failed. Cancel this refill below and order again.');
    } catch (e) { fail(e); } finally { setBusy(false); }
  }

  if (waiting?.payment) {
    return (
      <Screen>
        <Brand subtitle="Pay for your refill" />
        <Card title={`Pay ${formatINR(waiting.pay_paise)}`} tone="accent">
          <P muted>Goods worth {formatINR(waiting.total_mrp_paise)} at MRP. The brands start packing once the payment gateway confirms the money.</P>
          {waiting.payment.test_mode ? (
            <>
              <Notice tone="warning">TEST PAYMENT GATEWAY — no real money. In the live app you pay on the Razorpay screen.</Notice>
              <Button title="I have paid (test)" busy={busy} onPress={() => void decide(true)} />
              <Button title="Payment failed (test)" variant="outline" disabled={busy} onPress={() => void decide(false)} />
            </>
          ) : <Button title={`Pay ${formatINR(waiting.pay_paise)} with Razorpay`} busy={busy} onPress={() => { setBusy(true); setErr(null);
              void payWithRazorpay(supabase as unknown as FunctionsClient, waiting.payment!.id, 'Refill').then((r) => { if (r.ok) router.replace('/orders?placed=1'); else setErr(r.message); })
                .catch(fail).finally(() => setBusy(false)); }} />}
          <Button title="Cancel this refill" variant="ghost" disabled={busy} onPress={() => void cancelMyOrder(rpc(), waiting.order, 'Cancelled before paying').then(() => router.replace('/orders')).catch(fail)} />
        </Card>
        {err && <Notice tone="danger">{err}</Notice>}
      </Screen>
    );
  }

  return (
    <Screen>
      <Brand subtitle="Your cart" />
      <Card title={due > 0 ? 'Your upgrade order' : refill ? 'Refill' : 'Your first order'} tone="accent">
        {due > 0 ? <Notice tone="warning">Upgrade order due: {formatINR(due)} at MRP (2 × your top-up). Refill, replace and refund are paused until you place it. No payment — goods against your fee.</Notice> : null}
        <P size={26} bold>{formatINR(total)} <P muted size={16}>at MRP</P></P>
        <View style={{ height: 12, borderRadius: 6, backgroundColor: t.border, overflow: 'hidden' }} accessibilityRole="progressbar" accessibilityValue={{ now: pct, min: 0, max: 100 }}>
          <View style={{ width: `${pct}%`, height: '100%', backgroundColor: check.ok ? t.success : t.primary }} />
        </View>
        {refill
          ? room ? <P muted>Free in your limit: {formatINR(room.free_paise)} (limit {formatINR(room.limit_paise)} − stock {formatINR(room.stock_paise)} − on the way {formatINR(room.on_the_way_paise)}).</P> : null
          : s ? <P muted>Limit {formatINR(limit)}. First order between {formatINR(first.min)} and {formatINR(first.max)} (95%–105%).</P> : null}
        {refill && pay != null && lines.length ? <P size={20} bold>You pay {formatINR(pay)} <P muted size={14}>(you earn {formatINR(total - pay)} when it sells at MRP)</P></P> : null}
        <P bold>{!s ? 'Loading your limit…' : lines.length ? check.message : 'Add boxes from the catalogue'}</P>
      </Card>
      {brands.map((b) => (
        <Card key={b} title={b}>
          {lines.filter((l) => l.unit.brand_name === b).map((l) => {
            const lp = refill ? refillPay([l], prices) : null;
            return (
              <View key={l.key} style={{ flexDirection: 'row', gap: 10, alignItems: 'center' }}>
                {l.image ? <Image source={{ uri: l.image }} style={{ width: 56, height: 56, borderRadius: 8 }} /> : null}
                <View style={{ flex: 1 }}>
                  <P bold>{l.unit.product_name}</P>
                  <P muted size={14}>{l.unit.code} · {l.label}</P>
                  <P size={15}>{l.boxes} × {formatINR(l.box_mrp_paise)} = {formatINR(l.boxes * l.box_mrp_paise)} at MRP</P>
                  {lp != null ? <P size={14} muted>You pay {formatINR(lp)}{l.contents[0] && prices[l.contents[0].sku_id] ? ` · your margin ${prices[l.contents[0].sku_id]!.margin_bps / 100}%` : ''}</P> : null}
                </View>
                <View style={{ gap: 4 }}>
                  <Button title="+" variant="outline" onPress={() => void save(lines.map((x) => (x.key === l.key ? { ...x, boxes: x.boxes + 1 } : x)))} />
                  <Button title="−" variant="outline" onPress={() => void save(lines.flatMap((x) => (x.key === l.key ? (x.boxes > 1 ? [{ ...x, boxes: x.boxes - 1 }] : []) : [x])))} />
                </View>
              </View>
            );
          })}
        </Card>
      ))}
      {err && <Notice tone="danger">{err}</Notice>}
      {refill && due > 0 ? <Button title="Place upgrade order" busy={busy} disabled={!check.ok || !lines.length} onPress={() => void upgrade()} /> : refill ? (
        <>
          <Button title={pay != null ? `Pay ${formatINR(pay)} by UPI` : 'Pay by UPI'} busy={busy} disabled={!check.ok || !lines.length} onPress={() => void order('upi')} />
          <Button title="Pay by card" variant="outline" disabled={busy || !check.ok || !lines.length} onPress={() => void order('card')} />
          {credit > 0 ? <Button title={total <= credit ? `Order as replacement — no payment (credit ${formatINR(credit)})` : `Replace credit ${formatINR(credit)} — reduce the cart to use it`}
            variant="outline" disabled={busy || total > credit || !check.ok} onPress={() => void replace()} /> : null}
          {room && pay != null && room.balance_paise >= pay
            ? <Button title={`Pay from my QAPDA balance (${formatINR(room.balance_paise)})`} variant="outline" disabled={busy || !check.ok} onPress={() => void order('balance')} /> : null}
        </>
      ) : <Button title="Place order" busy={busy} disabled={!s || !check.ok || !lines.length} onPress={() => void placeFirst()} />}
      {refill && sug.length ? (
        <Card title="Suggested for your refill">
          <P muted size={14}>Sold in your shop or online, or missed online for want of stock, in the last 14 days — more than you have on the shelf.</P>
          {sug.slice(0, 8).map((x) => <P key={x.sku_id} size={14}>{x.label}: <P bold>{x.suggest}</P> (sold {x.sold}{x.missed ? `, missed ${x.missed}` : ''}, on shelf {x.in_stock})</P>)}
        </Card>
      ) : null}
      <Button title="Add more" variant="outline" onPress={() => router.push('/catalogue')} />
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
