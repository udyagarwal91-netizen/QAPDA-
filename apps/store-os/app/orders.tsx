/** My orders: one order split by brand; status per brand; cancel while no brand has started packing. */
import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Platform } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { cancelMyOrder } from '@qapda/orders';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen } from '../src/ui';

interface Sub { id: string; status: string; total_mrp_paise: number; pieces: number; org_id: string; cancel_reason: string | null }
interface Order { id: string; status: string; total_mrp_paise: number; placed_at: string; cancel_reason: string | null; sub_orders: Sub[] }
const STATUS: Record<string, string> = { placed: 'Waiting for the brand', packing: 'Brand is packing', dispatched: 'On the way', received: 'Received', cancelled: 'Cancelled' };

export default function Orders() {
  const { placed } = useLocalSearchParams<{ placed?: string }>();
  const [orders, setOrders] = useState<Order[] | null>(null);
  const [brands, setBrands] = useState<Record<string, string>>({});
  const [err, setErr] = useState<string | null>(null);
  const load = useCallback(() => {
    void supabase.schema('orders').from('b2b_orders').select('id, status, total_mrp_paise, placed_at, cancel_reason, sub_orders(id, status, total_mrp_paise, pieces, org_id, cancel_reason)')
      .order('placed_at', { ascending: false }).then(({ data }) => setOrders((data ?? []) as Order[]));
    void supabase.schema('catalog').rpc('live_brands').then(({ data }) => setBrands(Object.fromEntries(((data ?? []) as Array<{ id: string; name: string }>).map((b) => [b.id, b.name]))));
  }, []);
  useFocusEffect(load);

  async function cancel(o: Order) {
    const ok = Platform.OS === 'web' ? window.confirm('Cancel this whole order? The stock goes back to the brands.') : true;
    if (!ok) return;
    try { await cancelMyOrder(rpc(), o.id, 'Cancelled by the shop'); load(); } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); }
  }

  return (
    <Screen>
      <Brand subtitle="My orders" />
      {placed ? <Notice tone="success">Order placed. Each brand packs its part and ships it to you.</Notice> : null}
      {err && <Notice tone="danger">{err}</Notice>}
      {orders === null ? <Card><P muted>Loading…</P></Card> : orders.length === 0 ? <Card><P muted>No orders yet.</P></Card> : orders.map((o) => (
        <Card key={o.id} title={`${formatINR(o.total_mrp_paise)} at MRP · ${new Date(o.placed_at).toLocaleDateString('en-IN', { dateStyle: 'medium' })}`}>
          {o.status === 'cancelled' ? <Notice tone="danger">Cancelled{o.cancel_reason ? `: ${o.cancel_reason}` : ''}</Notice> : null}
          {o.sub_orders.map((s) => (
            <P key={s.id}>{brands[s.org_id] ?? 'Brand'} — {s.pieces} pcs · {formatINR(s.total_mrp_paise)} · <P bold>{STATUS[s.status] ?? s.status}</P>{s.status === 'cancelled' && s.cancel_reason ? ` (${s.cancel_reason})` : ''}</P>
          ))}
          {o.status === 'placed' && o.sub_orders.every((s) => s.status === 'placed') ? <Button title="Cancel this order" variant="outline" onPress={() => void cancel(o)} /> : null}
        </Card>
      ))}
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
