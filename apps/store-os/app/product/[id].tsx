/** One product: choose a box type, the colours and sizes it allows, and how many boxes (PRD 15.3). */
import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useMemo, useState } from 'react';
import { ActivityIndicator, Image, Text, View } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { boxMrp, boxProblem, lockedContents, maxBoxes, type BoxItem, type CartUnit } from '@qapda/orders';
import { cartSkuQty, readCart, addToCart } from '../../src/cart';
import { imageUrl, loadProduct, type ProductDetail } from '../../src/catalog';
import { Brand, Button, Card, Choice, Notice, P, Screen, useTheme } from '../../src/ui';

const TYPE: Record<string, string> = {
  'buyer_picks_one|brand_locks_ratio': 'Solid pack', 'buyer_picks_one|buyer_splits_total': 'Solid pack, open sizes', 'buyer_picks_one|any_size_moq': 'Solid loose',
  'brand_locks_set|brand_locks_ratio': 'Assorted pack', 'brand_locks_set|buyer_splits_total': 'Assorted, open sizes', 'brand_locks_set|any_size_moq': 'Assorted loose',
  'buyer_picks_several|brand_locks_ratio': 'Buyer-assorted pack', 'buyer_picks_several|buyer_splits_total': 'Buyer-assorted, open sizes', 'buyer_picks_several|any_size_moq': 'Fully loose',
  'none|brand_locks_ratio': 'Size set', 'none|buyer_splits_total': 'Open size set', 'none|any_size_moq': 'Loose (MOQ)',
};
const typeName = (u: CartUnit) => u.name || TYPE[`${u.has_colours ? u.colour_rule : 'none'}|${u.size_rule}`] || u.code;

function Stepper({ label, value, onChange, max }: { label: string; value: number; onChange: (v: number) => void; max?: number }) {
  const t = useTheme();
  return (
    <View style={{ flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 8 }}>
      <Text style={{ color: t.text, fontSize: 16, flex: 1 }}>{label}</Text>
      <View style={{ flexDirection: 'row', alignItems: 'center', gap: 4 }}>
        <View style={{ width: 52 }}><Button title="−" variant="outline" onPress={() => onChange(Math.max(0, value - 1))} /></View>
        <Text accessibilityLabel={`${label} quantity`} style={{ color: t.text, fontSize: 18, fontWeight: '700', minWidth: 36, textAlign: 'center' }}>{value}</Text>
        <View style={{ width: 52 }}><Button title="+" variant="outline" disabled={max !== undefined && value >= max} onPress={() => onChange(value + 1)} /></View>
      </View>
    </View>
  );
}

export default function Product() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const [p, setP] = useState<ProductDetail | null | undefined>(undefined);
  const [unitId, setUnitId] = useState<string | null>(null);
  const [one, setOne] = useState<string | null>(null);
  const [many, setMany] = useState<string[]>([]);
  const [alloc, setAlloc] = useState<Record<string, number>>({});
  const [boxes, setBoxes] = useState(1);
  const [inCart, setInCart] = useState<Record<string, number>>({});
  const [msg, setMsg] = useState<{ tone: 'danger' | 'success'; text: string } | null>(null);
  useEffect(() => { void loadProduct(String(id)).then((x) => { setP(x); setUnitId(x?.units[0]?.id ?? null); }); void readCart().then((c) => setInCart(cartSkuQty(c))); }, [id]);

  const u = p?.units.find((x) => x.id === unitId) ?? null;
  const cr = u ? (u.has_colours ? u.colour_rule : 'none') : 'none';
  const colourNames = p?.colours.map((c) => c.name) ?? [];
  const scope = !u ? [] : cr === 'brand_locks_set' ? (u.rule_detail.locked_colours ?? []) : cr === 'buyer_picks_one' ? (one ? [one] : []) : cr === 'buyer_picks_several' ? many : [null];

  const contents: BoxItem[] = useMemo(() => {
    if (!u || !p) return [];
    if (u.size_rule === 'brand_locks_ratio') {
      if (cr === 'buyer_picks_several') return many.flatMap((c) => lockedContents({ ...u, colour_rule: 'buyer_picks_one' }, p.skus, c) ?? []);
      return lockedContents(u, p.skus, one ?? undefined) ?? [];
    }
    return Object.entries(alloc).filter(([, q]) => q > 0).map(([sku_id, qty]) => ({ sku_id, qty }));
  }, [u, p, cr, one, many, alloc]);

  if (p === undefined) return <Screen><Brand /><ActivityIndicator /></Screen>;
  if (p === null || !u) return <Screen><Brand /><Notice tone="danger">This product is not available.</Notice><Button title="Back" variant="ghost" onPress={() => router.back()} /></Screen>;

  const problem = boxProblem(u, p.skus, contents);
  const value = boxMrp(p.skus, contents);
  const max = problem ? 0 : maxBoxes(p.skus, contents, inCart);
  const img = (() => {
    const tag = scope[0] ?? 'All';
    const im = p.images.find((i) => i.colour_tag === tag) ?? p.images[0];
    return im ? imageUrl(im.path) : null;
  })();
  const resetChoices = () => { setOne(null); setMany([]); setAlloc({}); setBoxes(1); setMsg(null); };

  async function add() {
    if (!u || !p) return;
    if (problem) return setMsg({ tone: 'danger', text: problem });
    if (boxes < 1 || boxes > max) return setMsg({ tone: 'danger', text: max ? `At most ${max} boxes are in stock` : 'Out of stock' });
    const label = contents.map((c) => { const k = p.skus.find((s) => s.id === c.sku_id)!; return `${k.colour ? k.colour + ' ' : ''}${k.size}×${c.qty}`; }).join(', ');
    await addToCart({ key: `${u.id}|${JSON.stringify([...contents].sort((a, b) => a.sku_id.localeCompare(b.sku_id)))}`, unit: u, boxes, contents, box_mrp_paise: value, label, image: img });
    setInCart(cartSkuQty(await readCart()));
    setMsg({ tone: 'success', text: `${boxes} box${boxes === 1 ? '' : 'es'} added to your cart.` });
  }

  return (
    <Screen>
      <Brand subtitle={p.brand_name} />
      {img ? <Image source={{ uri: img }} style={{ width: '100%', aspectRatio: 1, borderRadius: 14 }} accessibilityLabel={p.name} /> : null}
      <P size={22} bold>{p.name}</P>
      {p.description ? <P muted>{p.description}</P> : null}
      <Card title="Box type">
        {p.units.map((x) => <Choice key={x.id} label={typeName(x)} detail={`${x.code} · ${x.pieces_per_box} pcs per box`} selected={x.id === u.id} onPress={() => { setUnitId(x.id); resetChoices(); }} />)}
      </Card>
      {cr === 'buyer_picks_one' && <Card title="Choose your colour">
        {colourNames.map((c) => <Choice key={c} label={c} selected={one === c} onPress={() => { setOne(c); setAlloc({}); }} />)}
      </Card>}
      {cr === 'buyer_picks_several' && <Card title={`Choose at least ${u.rule_detail.min_colours ?? 2} colours`}>
        {colourNames.map((c) => <Choice key={c} label={c} selected={many.includes(c)} onPress={() => setMany(many.includes(c) ? many.filter((x) => x !== c) : [...many, c])} />)}
      </Card>}
      {cr === 'brand_locks_set' && <Card title="Colours in this box"><P>{(u.rule_detail.locked_colours ?? []).join(', ')}</P></Card>}
      {u.size_rule === 'brand_locks_ratio' && <Card title="Sizes in each colour"><P>{Object.entries(u.rule_detail.ratio ?? {}).filter(([, q]) => q).map(([s, q]) => `${s} × ${q}`).join(', ')}</P></Card>}
      {u.size_rule !== 'brand_locks_ratio' && scope.length > 0 && scope[0] !== undefined && (
        <Card title={u.size_rule === 'buyer_splits_total' ? `Split ${u.rule_detail.per_colour ?? 0} pieces in each colour` : `Choose any ${u.pieces_per_box} pieces`}>
          {(cr === 'none' ? [null] : cr === 'brand_locks_set' && u.size_rule === 'any_size_moq' ? (u.rule_detail.locked_colours ?? []) : scope).map((c) => (
            <View key={c ?? '-'} style={{ gap: 6 }}>
              {c ? <P bold>{c}</P> : null}
              {p.skus.filter((k) => c === null || k.colour === c).map((k) => (
                <Stepper key={k.id} label={`${k.size}`} value={alloc[k.id] ?? 0} onChange={(v) => setAlloc({ ...alloc, [k.id]: v })} />
              ))}
            </View>
          ))}
        </Card>
      )}
      <Card title="How many boxes">
        <Stepper label={`Boxes${max ? ` (up to ${max})` : ''}`} value={boxes} max={max || undefined} onChange={(v) => setBoxes(Math.max(1, v))} />
        <P>{contents.reduce((a, c) => a + c.qty, 0)} pcs per box · {formatINR(value)} at MRP per box</P>
        <P bold>Total {formatINR(value * boxes)} at MRP</P>
        {problem ? <P muted>{problem}</P> : null}
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <Button title="Add to cart" disabled={!!problem || max < 1} onPress={() => void add()} />
        <Button title="Go to cart" variant="outline" onPress={() => router.push('/cart')} />
      </Card>
      <Button title="Back to catalogue" variant="ghost" onPress={() => router.replace('/catalogue')} />
    </Screen>
  );
}
