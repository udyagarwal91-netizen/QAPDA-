/** Multi-brand catalogue: live brand products with approved MRPs (PRD 19; specs/store-os Buy). */
import { router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Image, Pressable, Text, View } from 'react-native';
import { countViews, sponsored } from '@qapda/engage';
import { formatINR } from '@qapda/ledger';
import { imageUrl, loadCatalogue, type CatalogProduct } from '../src/catalog';
import { readCart } from '../src/cart';
import { rpc } from '../src/supabase';
import { Brand, Button, Card, Choice, P, Screen, useTheme } from '../src/ui';

export default function Catalogue() {
  const t = useTheme();
  const [data, setData] = useState<{ brands: Array<{ id: string; name: string }>; products: CatalogProduct[] } | null>(null);
  const [brand, setBrand] = useState<string | null>(null);
  const [inCart, setInCart] = useState(0);
  const [ads, setAds] = useState<Map<string, string>>(new Map());   // product → campaign sponsored today (decision 0036)
  useFocusEffect(useCallback(() => {
    void sponsored(rpc(), 'shop').then((a) => { const m = new Map(a.map((x) => [x.product_id, x.campaign])); setAds(m); void countViews(rpc(), [...m.values()]).catch(() => undefined); }).catch(() => setAds(new Map()));
    void loadCatalogue().then(setData); void readCart().then((c) => setInCart(c.reduce((a, l) => a + l.boxes, 0))); }, []));
  if (!data) return <Screen><Brand subtitle="Buy from brands" /><ActivityIndicator /></Screen>;
  const shown = data.products.filter((p) => !brand || p.org_id === brand).sort((a, b) => Number(ads.has(b.id)) - Number(ads.has(a.id)));
  return (
    <Screen>
      <Brand subtitle="Buy from brands" />
      <Button title={inCart ? `Cart · ${inCart} box${inCart === 1 ? '' : 'es'}` : 'Cart is empty'} variant={inCart ? 'primary' : 'outline'} onPress={() => router.push('/cart')} />
      <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8 }}>
        <View style={{ minWidth: 100 }}><Choice label="All brands" selected={!brand} onPress={() => setBrand(null)} /></View>
        {data.brands.map((b) => <View key={b.id} style={{ minWidth: 100 }}><Choice label={b.name} selected={brand === b.id} onPress={() => setBrand(b.id)} /></View>)}
      </View>
      {shown.length === 0 ? <Card><P muted>No products to show yet.</P></Card> : shown.map((p) => (
        <Pressable key={p.id} accessibilityRole="link" accessibilityLabel={p.name} onPress={() => router.push(`/product/${p.id}`)}
          style={{ flexDirection: 'row', gap: 12, borderWidth: 1, borderColor: t.border, borderRadius: 14, padding: 10, backgroundColor: t.card }}>
          {p.image ? <Image source={{ uri: imageUrl(p.image) }} style={{ width: 84, height: 84, borderRadius: 10 }} accessibilityIgnoresInvertColors /> : <View style={{ width: 84, height: 84, borderRadius: 10, backgroundColor: t.accent }} />}
          <View style={{ flex: 1, gap: 2 }}>
            <Text style={{ color: t.text, fontWeight: '700', fontSize: 17 }}>{p.name}</Text>
            <Text style={{ color: t.muted }}>{p.brand_name}{p.category ? ` · ${p.category}` : ''}{ads.has(p.id) ? ' · Sponsored' : ''}</Text>
            <Text style={{ color: t.text }}>From {formatINR(p.from_mrp)} MRP · {p.units} box type{p.units === 1 ? '' : 's'}</Text>
          </View>
        </Pressable>
      ))}
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
