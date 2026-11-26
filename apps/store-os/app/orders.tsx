/** My orders: one order split by brand; status per brand; cancel while no brand has started packing. */
import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Platform, View } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { cancelMyOrder, PROBLEM_LABEL, reportBoxesNotReceived } from '@qapda/orders';
import { loadSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen } from '../src/ui';

interface Sub { id: string; status: string; total_mrp_paise: number; pieces: number; org_id: string; cancel_reason: string | null }
interface MyBox { sub_order_id: string; box_serial: string; box_no: number; received: boolean }
interface Problem { sub_order_id: string; kind: string; status: string; box_serials: string[]; pieces: string[] }
interface Order { id: string; kind: string; pay_paise: number | null; status: string; total_mrp_paise: number; placed_at: string; cancel_reason: string | null; sub_orders: Sub[] }
const STATUS: Record<string, string> = { awaiting_payment: 'Waiting for your payment', placed: 'Waiting for the brand', packing: 'Brand is packing', dispatched: 'On the way', received: 'Received', cancelled: 'Cancelled' };

export default function Orders() {
  const { placed } = useLocalSearchParams<{ placed?: string }>();
  const [orders, setOrders] = useState<Order[] | null>(null);
  const [brands, setBrands] = useState<Record<string, string>>({});
  const [err, setErr] = useState<string | null>(null);
  const [shop, setShop] = useState<string | null>(null);
  const [boxes, setBoxes] = useState<MyBox[]>([]);
  const [problems, setProblems] = useState<Problem[]>([]);
  const load = useCallback(() => {
    void loadSession().then((s) => {
      const id = s?.shop?.org_id ?? null;
      setShop(id);
      if (id) void supabase.schema('orders').rpc('my_boxes', { shop: id }).then(({ data }) => setBoxes((data ?? []) as MyBox[]));
    });
    void supabase.schema('orders').from('discrepancies').select('sub_order_id, kind, status, box_serials, pieces').then(({ data }) => setProblems((data ?? []) as Problem[]));
    void supabase.schema('orders').from('b2b_orders').select('id, kind, pay_paise, status, total_mrp_paise, placed_at, cancel_reason, sub_orders(id, status, total_mrp_paise, pieces, org_id, cancel_reason)')
      .order('placed_at', { ascending: false }).then(({ data }) => setOrders((data ?? []) as Order[]));
    void supabase.schema('catalog').rpc('live_brands').then(({ data }) => setBrands(Object.fromEntries(((data ?? []) as Array<{ id: string; name: string }>).map((b) => [b.id, b.name]))));
  }, []);
  useFocusEffect(load);

  async function cancel(o: Order) {
    const ok = Platform.OS === 'web' ? window.confirm('Cancel this whole order? The stock goes back to the brands.') : true;
    if (!ok) return;
    try { await cancelMyOrder(rpc(), o.id, 'Cancelled by the shop'); load(); } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); }
  }

  async function notCome(s: Sub, left: number) {
    const ok = Platform.OS === 'web' ? window.confirm(`Tell QAPDA and the brand that ${left} box(es) have not come?`) : true;
    if (!ok || !shop) return;
    try { await reportBoxesNotReceived(rpc(), shop, s.id); load(); } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); }
  }

  return (
    <Screen>
      <Brand subtitle="My orders" />
      {placed ? <Notice tone="success">Order placed. Each brand packs its part and ships it to you.</Notice> : null}
      {err && <Notice tone="danger">{err}</Notice>}
      {orders === null ? <Card><P muted>Loading…</P></Card> : orders.length === 0 ? <Card><P muted>No orders yet.</P></Card> : orders.map((o) => (
        <Card key={o.id} title={`${o.kind === 'refill' ? 'Refill' : o.kind === 'replace' ? 'Replacement' : 'First order'} · ${formatINR(o.total_mrp_paise)} at MRP${o.pay_paise ? ` (paid ${formatINR(o.pay_paise)})` : ''} · ${new Date(o.placed_at).toLocaleDateString('en-IN', { dateStyle: 'medium' })}`}>
          {o.status === 'cancelled' ? <Notice tone="danger">Cancelled{o.cancel_reason ? `: ${o.cancel_reason}` : ''}</Notice> : null}
          {o.sub_orders.map((s) => {
            const mine = boxes.filter((b) => b.sub_order_id === s.id);
            const got = mine.filter((b) => b.received).length;
            const probs = problems.filter((p) => p.sub_order_id === s.id && p.status === 'open');
            return (
              <View key={s.id} style={{ gap: 8 }}>
                <P>{brands[s.org_id] ?? 'Brand'} — {s.pieces} pcs · {formatINR(s.total_mrp_paise)} · <P bold>{STATUS[s.status] ?? s.status}</P>{s.status === 'cancelled' && s.cancel_reason ? ` (${s.cancel_reason})` : ''}</P>
                {mine.length && (s.status === 'dispatched' || s.status === 'received') ? <P muted>Boxes received: {got} of {mine.length}</P> : null}
                {probs.map((p, i) => <Notice key={i} tone="warning">{PROBLEM_LABEL[p.kind] ?? p.kind}{p.pieces.length ? ` (${p.pieces.length} piece(s))` : p.box_serials.length ? ` (${p.box_serials.length} box(es))` : ''} — QAPDA is looking into it.</Notice>)}
                {s.status === 'dispatched' ? <Button title="Receive boxes" onPress={() => router.push('/receive')} /> : null}
                {s.status === 'dispatched' && got > 0 && got < mine.length && !probs.some((p) => p.kind === 'boxes_not_received')
                  ? <Button title="The other boxes have not come" variant="outline" onPress={() => void notCome(s, mine.length - got)} /> : null}
              </View>
            );
          })}
          {(o.status === 'placed' || o.status === 'awaiting_payment') && o.sub_orders.every((s) => s.status === 'placed' || s.status === 'awaiting_payment') ? <Button title="Cancel this order" variant="outline" onPress={() => void cancel(o)} /> : null}
        </Card>
      ))}
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
