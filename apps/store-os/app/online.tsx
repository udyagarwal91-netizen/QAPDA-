/**
 * Online orders (PRD 5.2, 16.4, 19.1 "Sell online", "Deliver"). Set the shop's location and go online; accept orders;
 * pick each piece by scanning it; deliver with your own boy (enter the customer's 4-digit code) or call a QAPDA rider.
 * The money comes to you 12 hours after delivery, less QAPDA's cut (QAPDA pays the gateway fee).
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, Platform, View } from 'react-native';
import { acceptOrder, acceptSecondsLeft, declineOrder, deliver, handover, km, pickOrder, RETURN_STATUS, returnPickup, returnReceived, setShop, STATUS_LABEL, TEST_LOCATION, type CustomerOrder, type CustomerReturn } from '@qapda/b2c';
import { parseScan } from '@qapda/inventory-qr';
import { formatINR } from '@qapda/ledger';
import { Scanner } from '../src/scanner';
import { loadSession, type ShopSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Choice, Field, Notice, P, Screen } from '../src/ui';

interface Profile { lat: number; lng: number; pincode: string | null; online: boolean; own_delivery: boolean }

export default function Online() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [prof, setProf] = useState<Profile | null>(null);
  const [orders, setOrders] = useState<CustomerOrder[] | null>(null);
  const [picks, setPicks] = useState<Record<string, string[]>>({});
  const [code, setCode] = useState<Record<string, string>>({});
  const [door, setDoor] = useState<Record<string, string[]>>({});
  const [rets, setRets] = useState<CustomerReturn[]>([]);
  const [rscan, setRscan] = useState<Record<string, string[]>>({});
  const [pin, setPin] = useState('');
  const [msg, setMsg] = useState<{ tone: 'danger' | 'success' | 'warning'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(() => {
    void loadSession().then((x) => {
      setS(x);
      if (!x?.shop) return;
      void supabase.schema('b2c').from('shop_profiles').select('lat, lng, pincode, online, own_delivery').eq('org_id', x.shop.org_id).maybeSingle()
        .then(({ data }) => { setProf((data as Profile | null) ?? null); setPin((data as Profile | null)?.pincode ?? ''); });
      void supabase.schema('b2c').from('orders').select('*, order_lines(*)').eq('shop_id', x.shop.org_id).neq('status', 'awaiting_payment')
        .order('created_at', { ascending: false }).limit(50).then(({ data }) => setOrders((data ?? []) as CustomerOrder[]));
      void supabase.schema('b2c').from('returns').select('*').eq('shop_id', x.shop.org_id).in('status', ['approved', 'picked_up'])
        .order('created_at').then(({ data }) => setRets((data ?? []) as CustomerReturn[]));
    }).catch(() => setS(null));
  }, []);
  useFocusEffect(load);
  // Tick every second while an order waits for acceptance; reload every 20 s so moved or new orders show.
  const [, setTick] = useState(0);
  const waitingNew = (orders ?? []).some((o) => o.status === 'placed');
  useEffect(() => {
    if (!waitingNew) return;
    const t = setInterval(() => setTick((n) => n + 1), 1000); const r = setInterval(load, 20000);
    return () => { clearInterval(t); clearInterval(r); };
  }, [waitingNew, load]);

  if (s === null) return <Redirect href="/login?next=/online" />;
  if (s === undefined) return <Screen><Brand subtitle="Online orders" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/online" />;
  const shop = s.shop;
  if (!shop || shop.status !== 'approved' || !['franchisee_owner', 'cashier', 'delivery_boy'].includes(shop.role) || !s.b2cOn) {
    return <Screen><Brand subtitle="Online orders" /><Card title="Not open"><P muted>Online selling is not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const owner = shop.role === 'franchisee_owner';
  const act = async (f: () => Promise<unknown>, ok: string) => {
    setBusy(true); setMsg(null);
    try { await f(); setMsg({ tone: 'success', text: ok }); load(); } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  };
  const save = (p: { lat: number; lng: number }, online: boolean, own: boolean) =>
    act(() => setShop(rpc(), shop.org_id, { lat: p.lat, lng: p.lng, pincode: pin, online, own_delivery: own }), online ? 'Your shop is online.' : 'Your shop is offline.');
  const gps = () => new Promise<{ lat: number; lng: number }>((ok, fail) => {
    if (Platform.OS !== 'web' || !navigator.geolocation) return fail(new Error('Location is not available here'));
    navigator.geolocation.getCurrentPosition((x) => ok({ lat: x.coords.latitude, lng: x.coords.longitude }), () => fail(new Error('Location was not shared')), { timeout: 10000 });
  });
  const open = (orders ?? []).filter((o) => !['completed', 'cancelled', 'delivered', 'returned'].includes(o.status));
  const done = (orders ?? []).filter((o) => ['completed', 'cancelled', 'delivered', 'returned'].includes(o.status));

  return (
    <Screen>
      <Brand subtitle="Online orders" />
      {owner ? (
        <Card title={prof?.online ? 'Your shop is online' : 'Sell online'} tone={prof?.online ? 'accent' : undefined}>
          <P muted>Customers within 5 km see your brand stock at QAPDA's price. You deliver with your own boy (the delivery fee is yours) or a QAPDA rider. You get the sale 12 hours after delivery, less QAPDA's cut (QAPDA pays the gateway fee).</P>
          {prof ? <P size={14}>Location {prof.lat.toFixed(4)}, {prof.lng.toFixed(4)}{prof.pincode ? ` · PIN ${prof.pincode}` : ''} · {prof.own_delivery ? 'own delivery boy' : 'QAPDA riders only'}</P> : null}
          <Field label="PIN code" keyboardType="number-pad" maxLength={6} value={pin} onChangeText={setPin} />
          <Button title="Set location from this phone (GPS)" variant="outline" disabled={busy} onPress={() => void gps().then((p) => save(p, prof?.online ?? false, prof?.own_delivery ?? true)).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))} />
          <Button title="Use test location (MG Road, Bengaluru)" variant="ghost" disabled={busy} onPress={() => void save({ lat: TEST_LOCATION.lat + 0.004, lng: TEST_LOCATION.lng - 0.004 }, prof?.online ?? false, prof?.own_delivery ?? true)} />
          {prof ? <Button title={prof.online ? 'Go offline' : 'Go online'} busy={busy} onPress={() => void save(prof, !prof.online, prof.own_delivery)} /> : null}
          {prof ? <Choice label={prof.own_delivery ? 'Own delivery boy: on' : 'Own delivery boy: off'} detail="Tap to change" selected={prof.own_delivery} onPress={() => void save(prof, prof.online, !prof.own_delivery)} /> : null}
        </Card>
      ) : null}
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      {orders === null ? <Card><P muted>Loading…</P></Card> : open.length === 0 ? <Card><P muted>No online orders waiting.</P></Card> : open.map((o) => {
        const scanned = picks[o.id] ?? [];
        return (
          <Card key={o.id} title={`${formatINR(o.items_paise)} · ${o.order_lines.length} item${o.order_lines.length > 1 ? 's' : ''} · ${km(o.distance_m)}`}>
            <P bold>{STATUS_LABEL[o.status]}</P>
            {o.order_lines.map((l) => <P key={l.id} size={14}>{l.label}{l.piece_serial ? ` · ${l.piece_serial}` : ''}</P>)}
            <P muted size={13}>To: {o.address}{o.customer_phone ? ` · +${o.customer_phone.slice(0, 2)} ${o.customer_phone.slice(2)}` : ''}</P>
            {o.status === 'placed' ? (
              <View style={{ gap: 8 }}>
                {(() => { const left = acceptSecondsLeft(o as CustomerOrder & { offered_at?: string | null; paid_at?: string | null });
                  return <Notice tone={left > 60 ? 'info' : 'danger'}>{left > 0 ? `Accept within ${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')} — after that the order goes to another shop.` : 'Time is up — the order is moving to another shop.'}</Notice>; })()}
                <Button title="Accept" busy={busy} onPress={() => void act(() => acceptOrder(rpc(), o.id), 'Accepted. Pick the pieces.')} />
                <Button title="Decline — piece not on the shelf" variant="ghost" disabled={busy} onPress={() => void act(() => declineOrder(rpc(), o.id, 'Piece not on the shelf').then((r) => { if (r === 'cancelled') throw new Error('No other shop could take it — the order is cancelled and the customer refunded.'); }), 'Declined. The order went to another shop.')} />
                <Button title="Decline — shop closed" variant="ghost" disabled={busy} onPress={() => void act(() => declineOrder(rpc(), o.id, 'Shop closed').then(() => undefined), 'Declined.')} />
              </View>
            ) : null}
            {o.status === 'accepted' ? (
              <View style={{ gap: 8 }}>
                <P>Scan one piece for each brand item ({scanned.length} of {o.order_lines.filter((l) => l.sku_id).length}){o.order_lines.some((l) => !l.sku_id) ? ' — your own products just go in the bag' : ''}:</P>
                <Scanner label="Piece code" onScan={(t) => { const c = parseScan(t); if (c?.type === 'piece') setPicks((x) => ({ ...x, [o.id]: [...new Set([...(x[o.id] ?? []), c.serial])] })); }} />
                {scanned.map((p) => <P key={p} size={14}>{p}</P>)}
                <Button title="Packed" busy={busy} disabled={scanned.length !== o.order_lines.filter((l) => l.sku_id).length} onPress={() => void act(() => pickOrder(rpc(), o.id, scanned), 'Packed. Choose who delivers.')} />
                <Button title="Start again" variant="ghost" onPress={() => setPicks((x) => ({ ...x, [o.id]: [] }))} />
              </View>
            ) : null}
            {o.status === 'packed' ? (
              <View style={{ gap: 8 }}>
                {prof?.own_delivery !== false ? <Button title="My delivery boy takes it" busy={busy} onPress={() => void act(() => handover(rpc(), o.id, 'own'), 'Out for delivery. Enter the customer\'s code at the door.')} /> : null}
                <Button title="Call a QAPDA rider" variant="outline" disabled={busy} onPress={() => void act(() => handover(rpc(), o.id, 'qapda'), 'A QAPDA rider will pick it up. Hand over the parcel when the rider scans the pieces.')} />
              </View>
            ) : null}
            {o.status === 'ready_for_pickup' ? <Notice>Waiting for a QAPDA rider to collect it.</Notice> : null}
            {o.status === 'out_for_delivery' && o.delivery_by === 'own' ? (
              <View style={{ gap: 8 }}>
                <P muted size={13}>Try and Buy: tick anything the customer hands back at the door (refunded at once).</P>
                {o.order_lines.map((l) => <Choice key={l.id} label={`Handed back: ${l.label}`} selected={(door[o.id] ?? []).includes(l.id)}
                  onPress={() => setDoor((d) => ({ ...d, [o.id]: (d[o.id] ?? []).includes(l.id) ? (d[o.id] ?? []).filter((x) => x !== l.id) : [...(d[o.id] ?? []), l.id] }))} />)}
                <Field label="Customer's 4-digit code" keyboardType="number-pad" maxLength={4} value={code[o.id] ?? ''} onChangeText={(v) => setCode((x) => ({ ...x, [o.id]: v }))} />
                <Button title="Delivered" busy={busy} onPress={() => void act(() => deliver(rpc(), o.id, code[o.id] ?? '', door[o.id] ?? []), 'Delivered. The GST invoice is in the customer\'s app; the money comes to you after the 12-hour return window.')} />
              </View>
            ) : null}
            {o.status === 'out_for_delivery' && o.delivery_by === 'qapda' ? <Notice>With the QAPDA rider.</Notice> : null}
          </Card>
        );
      })}
      {rets.map((r) => {
        const o = (orders ?? []).find((x) => x.id === r.order_id);
        const pieces = (o?.order_lines ?? []).filter((l) => r.line_ids.includes(l.id));
        const sc = rscan[r.id] ?? [];
        return (
          <Card key={r.id} title={`Customer return · ${formatINR(r.refund_paise)}`}>
            <P bold>{RETURN_STATUS[r.status]}</P>
            <P size={14}>{pieces.map((l) => `${l.label} (${l.piece_serial})`).join(', ')} · reason: {r.reason}</P>
            {o ? <P muted size={13}>From: {o.address}</P> : null}
            {(r.status === 'approved' && r.pickup_by === 'own') || r.status === 'picked_up' ? (
              <View style={{ gap: 8 }}>
                <P>{r.status === 'approved' ? 'Collect from the customer: scan the returned pieces' : 'Back at the shop: scan the pieces to put them back in stock (refunds the customer)'} ({sc.length} of {pieces.length})</P>
                <Scanner label="Piece code" onScan={(t) => { const c = parseScan(t); if (c?.type === 'piece') setRscan((x) => ({ ...x, [r.id]: [...new Set([...(x[r.id] ?? []), c.serial])] })); }} />
                <Button title={r.status === 'approved' ? 'Collected' : 'Received — refund the customer'} busy={busy} disabled={sc.length !== pieces.length}
                  onPress={() => void act(() => (r.status === 'approved' ? returnPickup(rpc(), r.id, null, sc) : returnReceived(rpc(), r.id, sc)).then(() => setRscan((x) => ({ ...x, [r.id]: [] }))),
                    r.status === 'approved' ? 'Collected. Scan it again at the shop.' : 'Back in stock. The customer is refunded.')} />
              </View>
            ) : <Notice>A QAPDA rider is collecting it.</Notice>}
          </Card>
        );
      })}
      {done.length ? <Card title="Done">{done.slice(0, 20).map((o) => <P key={o.id} size={14}>{new Date(o.created_at).toLocaleDateString('en-IN', { dateStyle: 'medium' })} · {formatINR(o.items_paise)} · {STATUS_LABEL[o.status]}</P>)}</Card> : null}
      <Button title="Refresh" variant="outline" onPress={load} />
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
