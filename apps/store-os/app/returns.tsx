/**
 * Send goods back to the brand (PRD 18.2, 16.5): Replace (slow pieces for fast sellers of equal value, no money) or
 * Refund when leaving QAPDA (half the MRP of what the brand receives, from the fee). Only pieces within 30 days of
 * receipt with the QR sticker intact. One return box per brand; reverse freight is the shop's.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Platform, View } from 'react-native';
import { boxLabelPdf, parseScan } from '@qapda/inventory-qr';
import { formatINR } from '@qapda/ledger';
import { cancelReturn, checkReturnPiece, packReturns, replaceCredit, RETURN_PURPOSE_LABEL, sendReturn, type ReturnCheck, type ReturnPurpose } from '@qapda/orders';
import { Scanner } from '../src/scanner';
import { loadSession, type ShopSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Choice, Notice, P, Screen } from '../src/ui';

interface Ret { id: string; brand_id: string; purpose: ReturnPurpose; box_serial: string; pieces: string[]; mrp_paise: number; status: string;
  freight_paise: number | null; accepted: string[] | null; missing: string[] | null; accepted_mrp: number | null; refund_paise: number | null; created_at: string }
type Ok = Extract<ReturnCheck, { ok: true }>;
const STATUS: Record<string, string> = { packed: 'Packed — send it', sent: 'On the way to the brand', inspected: 'Checked by the brand', cancelled: 'Cancelled' };

function download(bytes: Uint8Array, name: string) {
  const url = URL.createObjectURL(new Blob([bytes as BlobPart], { type: 'application/pdf' }));
  const a = document.createElement('a'); a.href = url; a.download = name; a.click();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

export default function Returns() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [rets, setRets] = useState<Ret[] | null>(null);
  const [brands, setBrands] = useState<Record<string, string>>({});
  const [credit, setCredit] = useState(0);
  const [purpose, setPurpose] = useState<ReturnPurpose | null>(null);
  const [scanned, setScanned] = useState<Ok[]>([]);
  const [msg, setMsg] = useState<{ tone: 'danger' | 'warning' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(() => {
    void loadSession().then((x) => {
      setS(x);
      if (!x?.shop) return;
      void supabase.schema('orders').from('returns').select('*').order('created_at', { ascending: false }).then(({ data }) => setRets((data ?? []) as Ret[]));
      void supabase.schema('catalog').rpc('live_brands').then(({ data }) => setBrands(Object.fromEntries(((data ?? []) as Array<{ id: string; name: string }>).map((b) => [b.id, b.name]))));
      if (x.shop.role === 'franchisee_owner') void replaceCredit(rpc(), x.shop.org_id).then(setCredit).catch(() => setCredit(0));
    }).catch(() => setS(null));
  }, []);
  useFocusEffect(load);

  if (s === null) return <Redirect href="/login?next=/returns" />;
  if (s === undefined) return <Screen><Brand subtitle="Send goods back" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/returns" />;
  const shop = s.shop;
  if (!shop || shop.status !== 'approved' || shop.role !== 'franchisee_owner' || !s.returnsOn) {
    return <Screen><Brand subtitle="Send goods back" /><Card title="Not open"><P muted>Sending goods back is open to the shop owner once QAPDA switches it on.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const fail = (e: unknown) => setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' });
  const total = scanned.reduce((a, x) => a + x.sku.mrp_paise, 0);

  async function onScan(text: string) {
    setMsg(null);
    const code = parseScan(text);
    if (!code || code.type !== 'piece') { setMsg({ tone: 'danger', text: 'Scan the QR sticker on the piece.' }); return; }
    if (scanned.some((x) => x.serial === code.serial)) { setMsg({ tone: 'warning', text: `${code.serial} is already in the list.` }); return; }
    try {
      const r = await checkReturnPiece(rpc(), shop!.org_id, code.serial);
      if (!r.ok) { setMsg({ tone: 'danger', text: `${code.serial}: ${r.reason}` }); return; }
      setScanned((xs) => [...xs, r]);
      setMsg({ tone: 'success', text: `${r.serial} ✓ ${r.brand} · ${[r.sku.product, r.sku.colour, r.sku.size].filter(Boolean).join(' · ')}` });
    } catch (e) { fail(e); }
  }
  async function pack() {
    if (!purpose) return;
    const brandsN = new Set(scanned.map((x) => x.brand_id)).size;
    if (Platform.OS === 'web' && !window.confirm(`Pack ${scanned.length} piece(s) into ${brandsN} return box(es)? They come off your shelf.`)) return;
    setBusy(true); setMsg(null);
    try {
      const out = await packReturns(rpc(), shop!.org_id, scanned.map((x) => x.serial), purpose);
      setMsg({ tone: 'success', text: `${out.length} return box${out.length > 1 ? 'es' : ''} packed. Print each label, stick it on the box, then mark it sent.` });
      setScanned([]); setPurpose(null); load();
    } catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function label(r: Ret) {
    try {
      const pdf = await boxLabelPdf([{ serial: r.box_serial, boxNo: 1, boxCount: 1, orderRef: `RETURN · ${r.purpose === 'exit' ? 'REFUND' : 'REPLACE'}`,
        fromName: shop!.org_name, toName: brands[r.brand_id] ?? 'Brand', pieceSerials: r.pieces }]);
      if (Platform.OS === 'web') download(pdf, `return-${r.box_serial}.pdf`);
    } catch (e) { fail(e); }
  }
  const act = async (f: () => Promise<void>, ok: string) => { setBusy(true); setMsg(null); try { await f(); setMsg({ tone: 'success', text: ok }); load(); } catch (e) { fail(e); } finally { setBusy(false); } };

  return (
    <Screen>
      <Brand subtitle="Send goods back" />
      {credit > 0 ? (
        <Card title={`Replace credit ${formatINR(credit)}`} tone="accent">
          <P>The brand received your slow pieces. Order faster sellers worth up to {formatINR(credit)} at MRP — no payment.</P>
          <Button title="Order replacements" onPress={() => router.push('/catalogue')} />
        </Card>
      ) : null}
      {!purpose ? (
        <Card title="Send pieces back to the brand">
          <P muted>Only pieces received within the last 30 days, with the QR sticker intact. One box per brand. You pay the courier (reverse freight).</P>
          <Choice label={RETURN_PURPOSE_LABEL.replace} detail="Get credit to order faster-selling goods of the same MRP value. No money." selected={false} onPress={() => setPurpose('replace')} />
          <Choice label={RETURN_PURPOSE_LABEL.exit} detail="You get back half the MRP of what the brand receives, from your fee." selected={false} onPress={() => setPurpose('exit')} />
        </Card>
      ) : (
        <Card title={RETURN_PURPOSE_LABEL[purpose]}>
          <Scanner label="Piece code" startCamera onScan={(t) => void onScan(t)} />
          {scanned.map((x) => (
            <View key={x.serial} style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
              <View style={{ flex: 1 }}><P size={14}>{x.serial} · {x.brand} · {[x.sku.product, x.sku.colour, x.sku.size].filter(Boolean).join(' · ')}</P></View>
              <View style={{ width: 92 }}><Button title="Remove" variant="ghost" onPress={() => setScanned((xs) => xs.filter((y) => y.serial !== x.serial))} /></View>
            </View>
          ))}
          {scanned.length ? <P bold>{scanned.length} piece{scanned.length > 1 ? 's' : ''} · {formatINR(total)} at MRP{purpose === 'exit' ? ` · refund up to ${formatINR(Math.floor(total / 2))}` : ` · replace credit up to ${formatINR(total)}`}</P> : null}
          <Button title="Pack return boxes" busy={busy} disabled={!scanned.length} onPress={() => void pack()} />
          <Button title="Cancel" variant="ghost" onPress={() => { setPurpose(null); setScanned([]); setMsg(null); }} />
        </Card>
      )}
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      {rets === null ? <Card><P muted>Loading…</P></Card> : rets.filter((r) => r.status !== 'cancelled').map((r) => (
        <Card key={r.id} title={`${brands[r.brand_id] ?? 'Brand'} · box ${r.box_serial}`}>
          <P>{r.purpose === 'exit' ? 'Refund' : 'Replace'} · {r.pieces.length} pcs · {formatINR(r.mrp_paise)} at MRP · <P bold>{STATUS[r.status] ?? r.status}</P></P>
          {r.freight_paise ? <P muted size={13}>Reverse freight {formatINR(r.freight_paise)}</P> : null}
          {r.status === 'inspected' ? <P>{r.accepted?.length ?? 0} received by the brand{r.missing?.length ? `, ${r.missing.length} missing (QAPDA is looking into it)` : ''}{r.purpose === 'exit' ? ` · refund ${formatINR(r.refund_paise ?? 0)} to your balance` : ` · credit ${formatINR(r.accepted_mrp ?? 0)}`}</P> : null}
          {r.status === 'packed' ? (
            <>
              {Platform.OS === 'web' ? <Button title="Print box label" variant="outline" onPress={() => void label(r)} /> : null}
              <Button title="Mark sent" busy={busy} onPress={() => void act(() => sendReturn(rpc(), r.id), 'Marked sent. The brand checks the box when it arrives.')} />
              <Button title="Unpack (put the pieces back on the shelf)" variant="ghost" disabled={busy} onPress={() => void act(() => cancelReturn(rpc(), r.id), 'Unpacked. The pieces are back in your stock.')} />
            </>
          ) : null}
        </Card>
      ))}
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
