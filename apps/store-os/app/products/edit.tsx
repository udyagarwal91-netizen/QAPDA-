/** Add or change one of the shop's own products (owner only). The price is the shop's own. */
import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';
import { View } from 'react-native';
import { OWN_GST_RATES, ownItemProblems, rupeesToPaise, saveOwnItem, type OwnItem, type OwnItemInput } from '@qapda/catalog';
import { loadSession } from '../../src/session';
import { Scanner } from '../../src/scanner';
import { rpc, supabase } from '../../src/supabase';
import { Brand, Button, Card, Choice, Field, Notice, P, Screen } from '../../src/ui';

export default function EditProduct() {
  const { id } = useLocalSearchParams<{ id?: string }>();
  const [shop, setShop] = useState<string | null>(null);
  const [f, setF] = useState({ name: '', colour: '', size: '', hsn: '', gst: 500, price: '', mrp: '', code: '', stock: '', active: true });
  const [scan, setScan] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const set = (k: keyof typeof f) => (v: string) => setF((x) => ({ ...x, [k]: v }));

  useEffect(() => {
    void loadSession().then((s) => setShop(s?.shop?.role === 'franchisee_owner' ? s.shop.org_id : null));
    if (id) void supabase.schema('catalog').from('own_items').select('id, code, colour, size, price_paise, mrp_paise, stock, active, products(name, hsn, gst_bps)').eq('id', id).maybeSingle()
      .then(({ data }) => {
        const i = data as unknown as OwnItem | null;
        if (i) setF({ name: i.products.name, colour: i.colour ?? '', size: i.size ?? '', hsn: i.products.hsn, gst: i.products.gst_bps,
          price: String(i.price_paise / 100), mrp: i.mrp_paise ? String(i.mrp_paise / 100) : '', code: i.code, stock: '', active: i.active });
      });
  }, [id]);

  async function save() {
    setErr(null);
    const price = rupeesToPaise(f.price);
    const mrp = f.mrp.trim() ? rupeesToPaise(f.mrp) : null;
    if (price === null) return setErr('Enter your selling price in rupees, e.g. 99 or 99.50');
    if (f.mrp.trim() && mrp === null) return setErr('Enter the MRP in rupees, or leave it empty');
    const item: OwnItemInput = { name: f.name.trim(), colour: f.colour.trim(), size: f.size.trim(), hsn: f.hsn.trim(), gst_bps: f.gst, price_paise: price,
      mrp_paise: mrp, code: f.code.trim().toUpperCase().replace(/\s/g, ''), stock: id ? undefined : Number(f.stock || 0), active: f.active };
    const problems = ownItemProblems(item);
    if (problems.length) return setErr(problems.join('. '));
    setBusy(true);
    try {
      // The login details may still be loading if the form was filled quickly.
      const owner = shop ?? (await loadSession().then((s) => (s?.shop?.role === 'franchisee_owner' ? s.shop.org_id : null)));
      if (!owner) { setErr('Only the shop owner can add or change products'); return; }
      await saveOwnItem(rpc(), owner, id ?? null, item); router.replace('/products');
    }
    catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle={id ? 'Change product' : 'Add a product'} />
      <Card>
        <Field label="Name" value={f.name} onChangeText={set('name')} placeholder="e.g. Cotton socks" />
        <View style={{ flexDirection: 'row', gap: 8 }}>
          <View style={{ flex: 1 }}><Field label="Colour (optional)" value={f.colour} onChangeText={set('colour')} /></View>
          <View style={{ flex: 1 }}><Field label="Size (optional)" value={f.size} onChangeText={set('size')} /></View>
        </View>
        <View style={{ flexDirection: 'row', gap: 8 }}>
          <View style={{ flex: 1 }}><Field label="Your selling price (₹)" keyboardType="decimal-pad" value={f.price} onChangeText={set('price')} hint="GST included" /></View>
          <View style={{ flex: 1 }}><Field label="MRP (₹, optional)" keyboardType="decimal-pad" value={f.mrp} onChangeText={set('mrp')} /></View>
        </View>
        <Field label="HSN code" keyboardType="number-pad" value={f.hsn} onChangeText={(v) => set('hsn')(v.replace(/\D/g, ''))} hint="4–8 digits, on your purchase bill" />
        <P bold>GST</P>
        <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8 }}>
          {OWN_GST_RATES.map((g) => <View key={g} style={{ minWidth: 84 }}><Choice label={`${g / 100}%`} selected={f.gst === g} onPress={() => setF((x) => ({ ...x, gst: g }))} /></View>)}
        </View>
        <Field label="Barcode (optional)" autoCapitalize="characters" value={f.code} onChangeText={set('code')}
          hint="Leave empty and QAPDA makes a code for your labels. Or scan the barcode already on the goods." />
        {scan ? <Scanner label="Scan the barcode" startCamera onScan={(t) => { set('code')(t.trim().toUpperCase()); setScan(false); }} />
          : <Button title="Scan the barcode on the goods" variant="outline" onPress={() => setScan(true)} />}
        {!id ? <Field label="Pieces in stock now" keyboardType="number-pad" value={f.stock} onChangeText={(v) => set('stock')(v.replace(/\D/g, ''))} /> : null}
        {id ? <Choice label={f.active ? 'Sold at the POS' : 'Hidden from the POS'} detail="Tap to change" selected={f.active} onPress={() => setF((x) => ({ ...x, active: !x.active }))} /> : null}
        {err ? <Notice tone="danger">{err}</Notice> : null}
        <Button title={id ? 'Save changes' : 'Add product'} busy={busy} onPress={() => void save()} />
        <Button title="Cancel" variant="ghost" onPress={() => router.replace('/products')} />
      </Card>
    </Screen>
  );
}
