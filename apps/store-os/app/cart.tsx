/** Cart: boxes from all brands, value at MRP against the limit; the first order must be 95%–105% of it (decision 0010). */
import { router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Image, View } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { cartTotal, firstOrderCheck, placeFirstOrder } from '@qapda/orders';
import { clearCart, readCart, writeCart, type StoredLine } from '../src/cart';
import { loadSession, type ShopSession } from '../src/session';
import { rpc } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen, useTheme } from '../src/ui';

export default function Cart() {
  const t = useTheme();
  const [lines, setLines] = useState<StoredLine[]>([]);
  const [s, setS] = useState<ShopSession | null>(null);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  useFocusEffect(useCallback(() => { void readCart().then(setLines); void loadSession().then(setS); }, []));

  const save = async (next: StoredLine[]) => { setLines(next); await writeCart(next); };
  const total = cartTotal(lines);
  const limit = s?.fee?.limit_paise ?? 0;
  const check = firstOrderCheck(total, limit);
  const brands = [...new Set(lines.map((l) => l.unit.brand_name))];
  const pct = limit ? Math.min(100, Math.round((total / limit) * 100)) : 0;

  async function place() {
    if (!s?.shop) return;
    setBusy(true); setErr(null);
    try {
      await placeFirstOrder(rpc(), s.shop.org_id, lines.map((l) => ({ key: l.key, unit: l.unit, boxes: l.boxes, contents: l.contents })));
      await clearCart();
      router.replace('/orders?placed=1');
    } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle="Your cart" />
      <Card title="Your first order" tone="accent">
        <P size={26} bold>{formatINR(total)} <P muted size={16}>at MRP</P></P>
        <View style={{ height: 12, borderRadius: 6, backgroundColor: t.border, overflow: 'hidden' }} accessibilityRole="progressbar" accessibilityValue={{ now: pct, min: 0, max: 100 }}>
          <View style={{ width: `${pct}%`, height: '100%', backgroundColor: check.ok ? t.success : t.primary }} />
        </View>
        {s ? <P muted>Limit {formatINR(limit)}. First order between {formatINR(check.min)} and {formatINR(check.max)} (95%–105%).</P> : null}
        <P bold>{!s ? 'Loading your limit…' : lines.length ? check.message : 'Add boxes from the catalogue'}</P>
      </Card>
      {brands.map((b) => (
        <Card key={b} title={b}>
          {lines.filter((l) => l.unit.brand_name === b).map((l) => (
            <View key={l.key} style={{ flexDirection: 'row', gap: 10, alignItems: 'center' }}>
              {l.image ? <Image source={{ uri: l.image }} style={{ width: 56, height: 56, borderRadius: 8 }} /> : null}
              <View style={{ flex: 1 }}>
                <P bold>{l.unit.product_name}</P>
                <P muted size={14}>{l.unit.code} · {l.label}</P>
                <P size={15}>{l.boxes} × {formatINR(l.box_mrp_paise)} = {formatINR(l.boxes * l.box_mrp_paise)}</P>
              </View>
              <View style={{ gap: 4 }}>
                <Button title="+" variant="outline" onPress={() => void save(lines.map((x) => (x.key === l.key ? { ...x, boxes: x.boxes + 1 } : x)))} />
                <Button title="−" variant="outline" onPress={() => void save(lines.flatMap((x) => (x.key === l.key ? (x.boxes > 1 ? [{ ...x, boxes: x.boxes - 1 }] : []) : [x])))} />
              </View>
            </View>
          ))}
        </Card>
      ))}
      {err && <Notice tone="danger">{err}</Notice>}
      <Button title="Place order" busy={busy} disabled={!s || !check.ok || !lines.length} onPress={() => void place()} />
      <Button title="Add more" variant="outline" onPress={() => router.push('/catalogue')} />
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
