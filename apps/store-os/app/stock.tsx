/**
 * Stock (PRD 19.2, 19.5): one view of the shop — brand goods on sale-or-return, with days since receipt (day 25 warns:
 * return or replace now if a piece is not selling; day 30 closes returns), and a link to the shop's own products.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, View } from 'react-native';
import { auditDue, returnWindow, shopStock, type ShelfPiece } from '@qapda/inventory-qr';
import { formatINR } from '@qapda/ledger';
import { loadSession, type ShopSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Choice, Notice, P, Screen } from '../src/ui';

type Filter = 'all' | 'closing' | 'closed';

export default function Stock() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [pieces, setPieces] = useState<ShelfPiece[] | null>(null);
  const [lastAudit, setLastAudit] = useState<string | null | undefined>(undefined);
  const [filter, setFilter] = useState<Filter>('all');
  const [err, setErr] = useState<string | null>(null);
  useFocusEffect(useCallback(() => {
    void loadSession().then((x) => {
      setS(x);
      if (!x?.shop) return;
      shopStock(rpc(), x.shop.org_id).then(setPieces).catch((e: Error) => setErr(e.message));
      void supabase.schema('inventory').from('audits').select('finished_at').eq('org_id', x.shop.org_id).eq('status', 'finished')
        .order('finished_at', { ascending: false }).limit(1).then(({ data }) => setLastAudit((data?.[0] as { finished_at: string } | undefined)?.finished_at ?? null));
    }).catch(() => setS(null));
  }, []));

  if (s === null) return <Redirect href="/login?next=/stock" />;
  if (s === undefined) return <Screen><Brand subtitle="Stock" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/stock" />;
  if (!s.shop || s.shop.status !== 'approved' || !s.stockOn) {
    return <Screen><Brand subtitle="Stock" /><Card title="Not open"><P muted>The stock screen is not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const now = new Date().toISOString();
  const rows = (pieces ?? []).map((p) => ({ p, w: returnWindow(p.received_at, now) }));
  const closing = rows.filter((r) => r.w.stage === 'closing');
  const closed = rows.filter((r) => r.w.stage === 'closed');
  const shown = rows.filter((r) => filter === 'all' || r.w.stage === filter);
  const value = rows.reduce((a, r) => a + r.p.sku.mrp_paise, 0);
  // Group the shown pieces by product · colour · size, oldest first.
  const groups = new Map<string, { label: string; brand: string; items: typeof shown }>();
  for (const r of shown) {
    const key = r.p.sku.id;
    const g = groups.get(key) ?? { label: [r.p.sku.product, r.p.sku.colour, r.p.sku.size].filter(Boolean).join(' · '), brand: r.p.brand, items: [] };
    g.items.push(r); groups.set(key, g);
  }

  return (
    <Screen>
      <Brand subtitle="Stock" />
      {err ? <Notice tone="danger">{err}</Notice> : null}
      <Card title={`${rows.length} brand pieces · ${formatINR(value)} at MRP`} tone="accent">
        <P muted>Goods from QAPDA on sale-or-return. A piece can go back to the brand (return or replace) for 30 days from the day you received it.</P>
        {closing.length ? <Notice tone="warning">{closing.length === 1 ? '1 piece closes' : `${closing.length} pieces close`} for return within 5 days — return or replace {closing.length === 1 ? 'it' : 'them'} now if not selling.</Notice> : null}
        {s.auditOn && pieces !== null && auditDue(lastAudit ?? null, now) && rows.length
          ? <Notice tone="warning">Stock count due{lastAudit ? ` — last one on ${new Date(lastAudit).toLocaleDateString('en-IN', { dateStyle: 'medium' })}` : ''}.</Notice> : null}
        {s.auditOn ? <Button title="Count stock" variant={auditDue(lastAudit ?? null, now) ? 'primary' : 'outline'} onPress={() => router.push('/audit')} /> : null}
      </Card>
      <View style={{ flexDirection: 'row', gap: 8 }}>
        {([['all', `All ${rows.length}`], ['closing', `Closing ${closing.length}`], ['closed', `Past 30 days ${closed.length}`]] as Array<[Filter, string]>).map(([k, t]) => (
          <View key={k} style={{ flex: 1 }}><Choice label={t} selected={filter === k} onPress={() => setFilter(k)} /></View>
        ))}
      </View>
      {pieces === null ? <Card><P muted>Loading…</P></Card> : groups.size === 0 ? <Card><P muted>Nothing here.</P></Card> : [...groups.values()].map((g) => (
        <Card key={g.label + g.brand} title={`${g.label} × ${g.items.length}`}>
          <P muted size={13}>{g.brand} · MRP {formatINR(g.items[0]!.p.sku.mrp_paise)}</P>
          {g.items.map(({ p, w }) => (
            <P key={p.serial} size={14} bold={w.stage !== 'open'}>
              {p.serial} · day {w.days} · {w.stage === 'closed' ? 'no longer returnable' : w.stage === 'closing' ? `return closes in ${w.daysLeft} day${w.daysLeft === 1 ? '' : 's'}` : `${w.daysLeft} days left to return`}
            </P>
          ))}
        </Card>
      ))}
      {s.ownOn ? <Button title="My own products" variant="outline" onPress={() => router.push('/products')} /> : null}
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
