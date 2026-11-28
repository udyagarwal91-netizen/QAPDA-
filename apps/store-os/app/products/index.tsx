/**
 * My products: the shop's own goods (PRD 19.4) — not QAPDA goods. The owner adds them and sets the price; the owner
 * or cashier counts stock in; labels with a QR code are printed for goods without a barcode.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Platform, View } from 'react-native';
import { adjustOwnStock, answerPriceSuggestion, type OwnItem } from '@qapda/catalog';
import { ONLINE_STATUS, requestOwnOnline } from '@qapda/b2c';
import { A4_24, ROLL_50x25, shopLabelPdf } from '@qapda/inventory-qr';
import { formatINR } from '@qapda/ledger';
import { loadSession, type ShopSession } from '../../src/session';
import { rpc, supabase } from '../../src/supabase';
import { Brand, Button, Card, Field, Notice, P, Screen } from '../../src/ui';

function download(bytes: Uint8Array, name: string) {
  const url = URL.createObjectURL(new Blob([bytes as BlobPart], { type: 'application/pdf' }));
  const a = document.createElement('a'); a.href = url; a.download = name; a.click();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

export default function Products() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [items, setItems] = useState<OwnItem[] | null>(null);
  const [q, setQ] = useState('');
  const [open, setOpen] = useState<string | null>(null);
  const [count, setCount] = useState('');
  const [msg, setMsg] = useState<{ tone: 'danger' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(() => {
    void loadSession().then(setS).catch(() => setS(null));
    void supabase.schema('catalog').from('own_items').select('id, code, colour, size, price_paise, mrp_paise, stock, active, online_status, online_note, suggested_price_paise, suggestion_note, products(name, hsn, gst_bps)')
      .order('created_at', { ascending: false }).then(({ data }) => setItems((data ?? []) as unknown as OwnItem[]));
  }, []);
  useFocusEffect(load);

  if (s === null) return <Redirect href="/login?next=/products" />;
  if (s === undefined) return <Screen><Brand subtitle="My products" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/products" />;
  const shop = s.shop;
  if (!shop || shop.status !== 'approved' || !['franchisee_owner', 'cashier'].includes(shop.role) || !s.ownOn) {
    return <Screen><Brand subtitle="My products" /><Card title="Not open"><P muted>Own products are not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const owner = shop.role === 'franchisee_owner';
  const label = (i: OwnItem) => [i.products.name, i.colour, i.size].filter(Boolean).join(' · ');
  const shown = (items ?? []).filter((i) => !q.trim() || `${label(i)} ${i.code}`.toLowerCase().includes(q.trim().toLowerCase()));
  const n = Number(count);

  async function stock(i: OwnItem, sign: 1 | -1) {
    if (!Number.isInteger(n) || n <= 0) { setMsg({ tone: 'danger', text: 'Enter how many pieces' }); return; }
    setBusy(true); setMsg(null);
    try {
      const left = await adjustOwnStock(rpc(), shop!.org_id, i.id, sign * n, sign > 0 ? 'counted in' : 'correction');
      setMsg({ tone: 'success', text: `${label(i)}: ${left} in stock` }); setCount(''); load();
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  }

  async function labels(i: OwnItem, a4: boolean) {
    if (!Number.isInteger(n) || n <= 0 || n > 500) { setMsg({ tone: 'danger', text: 'Enter how many labels (1–500)' }); return; }
    setBusy(true); setMsg(null);
    try {
      const pdf = await shopLabelPdf(Array.from({ length: n }, () => ({ code: i.code, name: i.products.name, pricePaise: i.price_paise,
        variant: [i.colour, i.size].filter(Boolean).join(' · ') || undefined })), a4 ? A4_24 : ROLL_50x25);
      if (Platform.OS === 'web') download(pdf, `labels-${i.code}.pdf`);
      setMsg({ tone: 'success', text: `${n} label${n > 1 ? 's' : ''} ready to print.` });
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle="My products" />
      <P muted>Goods you buy yourself, outside QAPDA. You set the price. They sell at the POS on the same bill as brand goods.</P>
      {owner ? <Button title="Add a product" onPress={() => router.push('/products/edit')} /> : null}
      <Field label="Search" value={q} onChangeText={setQ} placeholder="Name or code" />
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      {items === null ? <Card><P muted>Loading…</P></Card> : shown.length === 0 ? <Card><P muted>{items.length ? 'Nothing matches.' : 'No products yet.'}</P></Card> : shown.map((i) => (
        <Card key={i.id} title={label(i)}>
          <P>{formatINR(i.price_paise)}{i.mrp_paise ? ` (MRP ${formatINR(i.mrp_paise)})` : ''} · <P bold>{i.stock} in stock</P>{i.active ? '' : ' · hidden from the POS'}</P>
          <P muted size={13}>Code {i.code} · HSN {i.products.hsn} · GST {i.products.gst_bps / 100}%</P>
          {s.b2cOn ? <P size={14}>Online: <P bold>{ONLINE_STATUS[(i as OwnItem & { online_status?: string }).online_status ?? 'off']}</P>{(i as OwnItem & { online_note?: string | null }).online_note ? ` — ${(i as OwnItem & { online_note?: string | null }).online_note}` : ''}</P> : null}
          {s.b2cOn && owner ? <Button title={['requested', 'approved'].includes((i as OwnItem & { online_status?: string }).online_status ?? 'off') ? 'Take off online' : 'Sell online (needs QAPDA approval)'} variant="ghost"
            onPress={() => { const on = !['requested', 'approved'].includes((i as OwnItem & { online_status?: string }).online_status ?? 'off');
              void requestOwnOnline(rpc(), shop.org_id, i.id, on).then((st) => { setMsg({ tone: 'success', text: `${label(i)}: ${ONLINE_STATUS[st]}` }); load(); }).catch((e: Error) => setMsg({ tone: 'danger', text: e.message })); }} /> : null}
          {owner && (i as OwnItem & { suggested_price_paise?: number | null }).suggested_price_paise ? (() => { const sp = (i as OwnItem & { suggested_price_paise: number; suggestion_note?: string | null });
            return (<View style={{ gap: 6 }}>
              <Notice tone="warning">{`QAPDA suggests ${formatINR(sp.suggested_price_paise)} instead of ${formatINR(i.price_paise)}${sp.suggestion_note ? ` — ${sp.suggestion_note}` : ''}. You decide.`}</Notice>
              <View style={{ flexDirection: 'row', gap: 8 }}>
                <View style={{ flex: 1 }}><Button title={`Use ${formatINR(sp.suggested_price_paise)}`} disabled={busy} onPress={() => void answerPriceSuggestion(rpc(), i.id, true).then((p) => { setMsg({ tone: 'success', text: `${label(i)}: price now ${formatINR(p)}` }); load(); }).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))} /></View>
                <View style={{ flex: 1 }}><Button title="Keep my price" variant="outline" disabled={busy} onPress={() => void answerPriceSuggestion(rpc(), i.id, false).then(() => { setMsg({ tone: 'success', text: `${label(i)}: kept your price` }); load(); }).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))} /></View>
              </View>
            </View>); })() : null}
          {open === i.id ? (
            <View style={{ gap: 8 }}>
              <Field label="How many" keyboardType="number-pad" value={count} onChangeText={(v) => setCount(v.replace(/\D/g, ''))} />
              <Button title="Add to stock" busy={busy} onPress={() => void stock(i, 1)} />
              <Button title="Remove from stock (correction)" variant="outline" disabled={busy} onPress={() => void stock(i, -1)} />
              <Button title="Print labels (roll)" variant="outline" disabled={busy} onPress={() => void labels(i, false)} />
              <Button title="Print labels (A4 sheet)" variant="outline" disabled={busy} onPress={() => void labels(i, true)} />
              <Button title="Close" variant="ghost" onPress={() => { setOpen(null); setCount(''); }} />
            </View>
          ) : (
            <View style={{ flexDirection: 'row', gap: 8 }}>
              <View style={{ flex: 1 }}><Button title="Stock & labels" variant="outline" onPress={() => { setOpen(i.id); setCount(''); setMsg(null); }} /></View>
              {owner ? <View style={{ flex: 1 }}><Button title="Edit" variant="outline" onPress={() => router.push(`/products/edit?id=${i.id}`)} /></View> : null}
            </View>
          )}
        </Card>
      ))}
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
