/**
 * Receive goods box by box (PRD 16.3). Scan the box label → see what is inside → one tap receives every piece
 * (the 30-day return window starts now). If something is missing, scan the pieces you have: the rest are reported
 * to QAPDA and the brand and are not added to your stock.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Platform } from 'react-native';
import { parseScan } from '@qapda/inventory-qr';
import { boxForReceiving, boxSummary, receiveDelivery, type BoxLookup, type Receipt } from '@qapda/orders';
import { Scanner } from '../src/scanner';
import { loadSession, type ShopSession } from '../src/session';
import { rpc } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen } from '../src/ui';

type Box = Extract<BoxLookup, { ok: true }>;
type Mode = { kind: 'scan' } | { kind: 'box'; box: Box } | { kind: 'count'; box: Box; have: string[] } | { kind: 'done'; box: Box; receipt: Receipt };

export default function Receive() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [mode, setMode] = useState<Mode>({ kind: 'scan' });
  const [msg, setMsg] = useState<{ tone: 'danger' | 'warning' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  useFocusEffect(useCallback(() => { loadSession().then(setS).catch(() => setS(null)); }, []));

  if (s === null) return <Redirect href="/login?next=/receive" />;
  if (s === undefined) return <Screen><Brand subtitle="Receive goods" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/receive" />;
  const shop = s.shop;
  if (!shop || shop.status !== 'approved' || !['franchisee_owner', 'cashier'].includes(shop.role) || !s.receiveOn) {
    return <Screen><Brand subtitle="Receive goods" /><Card title="Not open"><P muted>Receiving goods is not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }

  async function onBoxScan(text: string) {
    setMsg(null);
    const code = parseScan(text);
    if (!code) { setMsg({ tone: 'danger', text: 'That is not a QAPDA code. Scan the big QR on the box label.' }); return; }
    if (code.type === 'piece' && /q\.qapda\.in\/p\//.test(text)) { setMsg({ tone: 'warning', text: 'That is a piece sticker. Scan the label on the outside of the box.' }); return; }
    setBusy(true);
    try {
      const r = await boxForReceiving(rpc(), shop!.org_id, code.serial);
      if (!r.ok) setMsg({ tone: 'danger', text: r.reason });
      else setMode({ kind: 'box', box: r });
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
    finally { setBusy(false); }
  }

  async function receive(box: Box, missing: string[]) {
    if (missing.length && Platform.OS === 'web' && !window.confirm(`Report ${missing.length} piece(s) as missing? They will not be added to your stock.`)) return;
    setBusy(true); setMsg(null);
    try { setMode({ kind: 'done', box, receipt: await receiveDelivery(rpc(), shop!.org_id, box.box, missing) }); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
    finally { setBusy(false); }
  }

  function onPieceScan(box: Box, have: string[], text: string) {
    const code = parseScan(text);
    if (!code || code.type !== 'piece') { setMsg({ tone: 'danger', text: 'Scan the sticker on a piece.' }); return; }
    if (!box.pieces.some((p) => p.serial === code.serial)) { setMsg({ tone: 'danger', text: `${code.serial} is not in this box. Keep it aside and tell QAPDA.` }); return; }
    if (have.includes(code.serial)) { setMsg({ tone: 'warning', text: `${code.serial} was already scanned.` }); return; }
    setMsg({ tone: 'success', text: `${code.serial} ✓` });
    setMode({ kind: 'count', box, have: [...have, code.serial] });
  }

  const next = () => { setMsg(null); setMode({ kind: 'scan' }); };
  const header = (b: Box) => `Box ${b.box_no} of ${b.box_count} · ${b.brand}`;

  return (
    <Screen>
      <Brand subtitle="Receive goods" />
      {mode.kind === 'scan' && (
        <Card title="Scan the box label">
          <P muted>One scan adds every piece in the box to your stock. Their 30-day return window starts today.</P>
          <Scanner label="Box code, e.g. 2TU2R JKC8U" onScan={(t) => void onBoxScan(t)} />
          {busy ? <ActivityIndicator /> : null}
        </Card>
      )}

      {mode.kind === 'box' && (
        <Card title={header(mode.box)} tone="accent">
          <P bold>{mode.box.pieces.length} pieces inside</P>
          {boxSummary(mode.box.pieces).map((g) => <P key={g.sku_id}>{g.label} × {g.serials.length}</P>)}
          <Button title={`Receive all ${mode.box.pieces.length} pieces`} busy={busy} onPress={() => void receive(mode.box, [])} />
          <Button title="Something is missing" variant="outline" onPress={() => { setMsg(null); setMode({ kind: 'count', box: mode.box, have: [] }); }} />
          <Button title="Scan a different box" variant="ghost" onPress={next} />
        </Card>
      )}

      {mode.kind === 'count' && (() => {
        const missing = mode.box.pieces.filter((p) => !mode.have.includes(p.serial)).map((p) => p.serial);
        return (
          <Card title={header(mode.box)}>
            <P>Scan every piece you have. Pieces you do not scan are reported missing to QAPDA and the brand.</P>
            <Scanner label="Piece code" startCamera onScan={(t) => onPieceScan(mode.box, mode.have, t)} />
            {boxSummary(mode.box.pieces).map((g) => {
              const got = g.serials.filter((x) => mode.have.includes(x)).length;
              return <P key={g.sku_id} bold={got === g.serials.length}>{got === g.serials.length ? '✓ ' : ''}{g.label}: {got} of {g.serials.length}</P>;
            })}
            <Button title={missing.length ? `Receive ${mode.have.length}, report ${missing.length} missing` : `Receive all ${mode.have.length} pieces`}
              busy={busy} disabled={mode.have.length === 0 && missing.length === 0} onPress={() => void receive(mode.box, missing)} />
            <Button title="Back" variant="ghost" onPress={() => { setMsg(null); setMode({ kind: 'box', box: mode.box }); }} />
          </Card>
        );
      })()}

      {mode.kind === 'done' && (
        <Card title={`${header(mode.box)} received`} tone="accent">
          <P bold>{mode.receipt.received.length} pieces added to your stock.</P>
          <P muted>You can return them to the brand within 30 days (QR sticker intact).</P>
          {mode.receipt.missing.length ? <Notice tone="warning">{mode.receipt.missing.length} missing piece(s) reported to QAPDA and the brand: {mode.receipt.missing.join(', ')}</Notice> : null}
          {mode.receipt.skipped.length ? <Notice tone="warning">{mode.receipt.skipped.length} piece(s) could not be received and were reported.</Notice> : null}
          <P>{mode.receipt.boxes_left > 0 ? `${mode.receipt.boxes_left} more box(es) to come from ${mode.box.brand}.` : `Every box from ${mode.box.brand} for this order is received.`}</P>
          <Button title="Scan the next box" onPress={next} />
        </Card>
      )}

      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      <Button title="My orders" variant="outline" onPress={() => router.push('/orders')} />
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
