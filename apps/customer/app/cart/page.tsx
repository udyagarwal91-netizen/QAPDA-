'use client';
import { useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { km, nearbyShops, placeOrder, placeOrderAt, type NearbyShop } from '@qapda/b2c';
import { formatINR } from '@qapda/ledger';
import { rpc } from '@qapda/auth-ui';
import { testPaymentDecision } from '@qapda/pos';
import { payWithRazorpay, type FunctionsClient } from '@qapda/payments';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, Field, Input, Notice } from '@qapda/ui';
import { Frame } from '../../lib/frame';
import { getCart, getSpot, setCart, type CartItem } from '../../lib/store';

export default function Cart() {
  const router = useRouter();
  const [cart, setC] = useState<CartItem[]>([]);
  const [address, setAddress] = useState('');
  const [fee, setFee] = useState<number | null>(null);
  const [paying, setPaying] = useState<{ order: string; payment: string; total: number; test: boolean } | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [shops, setShops] = useState<NearbyShop[]>([]);
  const [store, setStore] = useState('');   // '' = nearest store that has everything
  useEffect(() => {
    setC(getCart());
    const sp = getSpot();
    if (sp) void nearbyShops(rpc(browserSupabase()), sp.lat, sp.lng).then(setShops).catch(() => setShops([]));
  }, []);
  const items = cart.reduce((a, c) => a + c.price_paise * c.qty, 0);
  useEffect(() => {
    if (!items) { setFee(null); return; }
    void browserSupabase().schema('b2c').rpc('delivery_fee', { items }).then(({ data }) => setFee((data as number) ?? null));
  }, [items]);
  const save = (c: CartItem[]) => { setC(c); setCart(c); };

  async function order() {
    const spot = getSpot();
    if (!spot) return router.push('/shop');
    const { data } = await browserSupabase().auth.getUser();
    if (!data.user) return router.push('/login?next=/cart');
    setBusy(true); setErr(null);
    try {
      const lines = cart.map((c) => (c.own_item_id ? { own_item_id: c.own_item_id, qty: c.qty } : { sku_id: c.sku_id, qty: c.qty }));
      const r = store ? await placeOrderAt(rpc(browserSupabase()), store, lines, address, spot.lat, spot.lng, 'upi')
        : await placeOrder(rpc(browserSupabase()), lines, address, spot.lat, spot.lng, 'upi');
      setPaying({ order: r.order, payment: r.payment.id, total: r.total_paise, test: r.payment.test_mode });
    } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); } finally { setBusy(false); }
  }
  async function decide(paid: boolean) {
    if (!paying) return;
    setBusy(true);
    try {
      await testPaymentDecision(rpc(browserSupabase()), paying.payment, paid);
      if (paid) { save([]); router.push(`/orders/${paying.order}`); } else setErr('Payment failed. Your order is not placed — try again.');
    } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); } finally { setBusy(false); }
  }

  if (paying) return (
    <Frame title="Pay">
      <Card><CardContent className="flex flex-col gap-3 pt-6">
        <p className="text-2xl font-semibold">{formatINR(paying.total)}</p>
        <p className="text-sm text-muted-foreground">Pay by UPI or card. No cash on delivery.</p>
        {paying.test ? (<>
          <Notice tone="warning">TEST PAYMENT GATEWAY — no real money. The live app opens Razorpay here.</Notice>
          <Button disabled={busy} onClick={() => void decide(true)}>Pay (test)</Button>
          <Button variant="outline" disabled={busy} onClick={() => void decide(false)}>Payment fails (test)</Button>
        </>) : <Button disabled={busy} onClick={() => { setBusy(true); setErr(null);
            void payWithRazorpay(browserSupabase() as unknown as FunctionsClient, paying.payment, 'QAPDA order').then((r) => { if (r.ok) { save([]); router.push(`/orders/${paying.order}`); } else setErr(r.message); })
              .catch((e: Error) => setErr(e.message)).finally(() => setBusy(false)); }}>Pay {formatINR(paying.total)} with Razorpay</Button>}
        {err && <Notice tone="danger">{err}</Notice>}
      </CardContent></Card>
    </Frame>
  );

  return (
    <Frame title="Your cart">
      {cart.length === 0 ? <Notice>Your cart is empty.</Notice> : (
        <Card><CardContent className="flex flex-col gap-3 pt-6">
          {cart.map((c) => (
            <div key={c.own_item_id ?? c.sku_id} className="flex items-center justify-between gap-2 text-sm">
              <span>{c.label} × {c.qty}</span>
              <span className="flex items-center gap-2">{formatINR(c.price_paise * c.qty)}
                <Button size="sm" variant="ghost" onClick={() => save(cart.flatMap((x) => (x !== c ? [x] : x.qty > 1 ? [{ ...x, qty: x.qty - 1 }] : [])))}>−</Button></span>
            </div>
          ))}
          <p className="text-sm">Items {formatINR(items)} · Delivery {fee === null ? '…' : fee === 0 ? 'free' : formatINR(fee)}</p>
          <p className="text-xl font-semibold">Total {formatINR(items + (fee ?? 0))}</p>
          {shops.length > 1 && !cart.some((c) => c.own_item_id) && (
            <Field label="From which store?">
              <select className="h-10 rounded-md border border-border bg-background px-3 text-sm" value={store} onChange={(e) => setStore(e.target.value)}>
                <option value="">Nearest store that has everything (fastest)</option>
                {shops.map((sh) => <option key={sh.shop_id} value={sh.shop_id}>{sh.name} · {km(sh.distance_m)}</option>)}
              </select>
            </Field>
          )}
          <Field label="Delivery address"><Input value={address} onChange={(e) => setAddress(e.target.value)} placeholder="House, street, landmark" /></Field>
          <Button disabled={busy || address.trim().length < 8} onClick={() => void order()}>Place order and pay</Button>
          {err && <Notice tone="danger">{err}</Notice>}
        </CardContent></Card>
      )}
    </Frame>
  );
}
