/**
 * Stock count (PRD 19.5, default monthly). Scan every brand piece on the shelf. When the owner finishes, any piece
 * still in stock that was not scanned is treated as sold: it can no longer be returned or replaced, and counts toward
 * the next refill. No money moves.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Platform } from 'react-native';
import { abandonAudit, auditMissing, auditScan, finishAudit, parseScan, startAudit, type ShelfPiece } from '@qapda/inventory-qr';
import { Scanner } from '../src/scanner';
import { loadSession, type ShopSession } from '../src/session';
import { rpc } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen } from '../src/ui';

export default function Audit() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [audit, setAudit] = useState<string | null>(null);
  const [counts, setCounts] = useState<{ found: number; in_stock: number } | null>(null);
  const [missing, setMissing] = useState<Array<{ serial: string; sku: ShelfPiece['sku'] }> | null>(null);
  const [result, setResult] = useState<{ in_stock: number; found: number; missing: string[] } | null>(null);
  const [msg, setMsg] = useState<{ tone: 'danger' | 'warning' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  useFocusEffect(useCallback(() => { loadSession().then(setS).catch(() => setS(null)); }, []));

  if (s === null) return <Redirect href="/login?next=/audit" />;
  if (s === undefined) return <Screen><Brand subtitle="Stock count" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/audit" />;
  const shop = s.shop;
  if (!shop || shop.status !== 'approved' || !['franchisee_owner', 'cashier'].includes(shop.role) || !s.auditOn) {
    return <Screen><Brand subtitle="Stock count" /><Card title="Not open"><P muted>The stock count is not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const owner = shop.role === 'franchisee_owner';
  const fail = (e: unknown) => setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' });

  async function begin() {
    setBusy(true); setMsg(null);
    try { setAudit(await startAudit(rpc(), shop!.org_id)); setMissing(null); } catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function onScan(text: string) {
    if (!audit) return;
    const code = parseScan(text);
    if (!code || code.type !== 'piece') { setMsg({ tone: 'danger', text: 'Scan the QR sticker on the piece.' }); return; }
    try {
      const r = await auditScan(rpc(), audit, code.serial);
      if (!r.ok) { setMsg({ tone: r.reason === 'Already counted' ? 'warning' : 'danger', text: `${code.serial}: ${r.reason}` }); setCounts((c) => (c ? { ...c, found: r.found } : c)); return; }
      setCounts({ found: r.found, in_stock: r.in_stock });
      setMsg({ tone: 'success', text: `${r.serial} ✓ ${[r.sku.product, r.sku.colour, r.sku.size].filter(Boolean).join(' · ')}` });
    } catch (e) { fail(e); }
  }
  async function check() {
    if (!audit) return;
    setBusy(true);
    try { setMissing(await auditMissing(rpc(), audit)); } catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function finish() {
    if (!audit || !missing) return;
    if (missing.length && Platform.OS === 'web' && !window.confirm(`${missing.length} piece(s) were not found. They will be treated as sold and can no longer be returned or replaced. Finish?`)) return;
    setBusy(true); setMsg(null);
    try { setResult(await finishAudit(rpc(), audit)); setAudit(null); } catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function stop() {
    if (!audit) return;
    setBusy(true);
    try { await abandonAudit(rpc(), audit); setAudit(null); setCounts(null); setMissing(null); setMsg({ tone: 'warning', text: 'Count stopped. Nothing was changed.' }); }
    catch (e) { fail(e); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle="Stock count" />
      {result ? (
        <Card title="Stock count finished" tone="accent">
          <P bold>{result.found} of {result.in_stock} brand pieces found.</P>
          {result.missing.length
            ? <Notice tone="warning">{result.missing.length} not found — treated as sold (no longer returnable; they count toward your next refill): {result.missing.join(', ')}</Notice>
            : <Notice tone="success">Every piece was found.</Notice>}
          <Button title="Stock" onPress={() => router.replace('/stock')} />
        </Card>
      ) : !audit ? (
        <Card title="Count every brand piece on your shelf">
          <P muted>Scan each piece's QR sticker. Pieces you cannot find are treated as sold when the owner finishes the count: they can no longer be returned or replaced. Your own products are not part of this count.</P>
          <Button title="Start counting" busy={busy} onPress={() => void begin()} />
        </Card>
      ) : (
        <Card title={counts ? `${counts.found} of ${counts.in_stock} counted` : 'Counting…'}>
          <Scanner label="Piece code" startCamera onScan={(t) => void onScan(t)} />
          {missing ? (
            missing.length ? (
              <>
                <Notice tone="warning">{missing.length} not counted yet:</Notice>
                {missing.slice(0, 50).map((m) => <P key={m.serial} size={14}>{m.serial} · {[m.sku.product, m.sku.colour, m.sku.size].filter(Boolean).join(' · ')}</P>)}
                {missing.length > 50 ? <P muted>…and {missing.length - 50} more</P> : null}
              </>
            ) : <Notice tone="success">Every piece in your stock is counted.</Notice>
          ) : null}
          <Button title="What is still missing?" variant="outline" busy={busy} onPress={() => void check()} />
          {owner && missing ? <Button title={missing.length ? `Finish — ${missing.length} not found` : 'Finish the count'} busy={busy} onPress={() => void finish()} /> : null}
          {!owner && missing ? <P muted>The shop owner finishes the count.</P> : null}
          <Button title="Stop without changing anything" variant="ghost" disabled={busy} onPress={() => void stop()} />
        </Card>
      )}
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
