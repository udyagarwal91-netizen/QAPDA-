'use client';
import { useParams, useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { nearby, type NearbyProduct } from '@qapda/b2c';
import { formatINR } from '@qapda/ledger';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, Notice } from '@qapda/ui';
import { Frame } from '../../../lib/frame';
import { getCart, getSpot, imageUrl, setCart } from '../../../lib/store';

export default function Product() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const [p, setP] = useState<NearbyProduct | null | undefined>(undefined);
  const [sku, setSku] = useState<string | null>(null);
  const [qty, setQty] = useState(1);
  const [msg, setMsg] = useState<string | null>(null);
  useEffect(() => {
    const s = getSpot();
    if (!s) { router.replace('/shop'); return; }
    nearby(rpc(browserSupabase()), s.lat, s.lng).then((all) => setP(all.find((x) => x.product_id === id) ?? null)).catch(() => setP(null));
  }, [id, router]);
  if (p === undefined) return <Frame><p className="text-sm text-muted-foreground">Loading…</p></Frame>;
  if (p === null) return <Frame><Notice>Not available near you.</Notice></Frame>;
  const chosen = p.skus.find((s) => s.sku_id === sku);
  const colours = [...new Set(p.skus.map((s) => s.colour ?? ''))];
  function add() {
    if (!chosen) return;
    const cart = getCart();
    const have = cart.find((c) => c.sku_id === chosen.sku_id);
    const already = have?.qty ?? 0;
    if (already + qty > chosen.in_stock) { setMsg(`Only ${chosen.in_stock} in stock nearby`); return; }
    if (have) have.qty += qty; else cart.push({ sku_id: chosen.sku_id, qty, label: [p!.name, chosen.colour, chosen.size].filter(Boolean).join(' · '), price_paise: chosen.price_paise, product_id: p!.product_id });
    setCart(cart); setMsg('Added to your cart.');
  }
  return (
    <Frame title={p.brand}>
      {imageUrl(p.image) && (
        // eslint-disable-next-line @next/next/no-img-element
        <img src={imageUrl(p.image)!} alt={p.name} className="aspect-square w-full rounded-lg object-cover" />
      )}
      <h1 className="text-xl font-semibold">{p.name}</h1>
      <Card><CardContent className="flex flex-col gap-3 pt-6">
        {colours.map((c) => (
          <div key={c} className="flex flex-col gap-2">
            {c && <p className="text-sm font-medium">{c}</p>}
            <div className="flex flex-wrap gap-2" role="radiogroup" aria-label={`Sizes ${c}`}>
              {p.skus.filter((s) => (s.colour ?? '') === c).map((s) => (
                <button key={s.sku_id} role="radio" aria-checked={sku === s.sku_id} aria-label={`${c} ${s.size}`.trim()} disabled={s.in_stock === 0} onClick={() => setSku(s.sku_id)}
                  className={`min-w-12 rounded-md border px-3 py-2 text-sm ${sku === s.sku_id ? 'border-primary bg-accent font-semibold' : 'border-border'} disabled:opacity-40`}>{s.size}</button>
              ))}
            </div>
          </div>
        ))}
        {chosen && <p className="text-lg font-semibold">{formatINR(chosen.price_paise)} {chosen.price_paise < chosen.mrp_paise
          ? <span className="text-sm font-normal text-muted-foreground"><span className="line-through">MRP {formatINR(chosen.mrp_paise)}</span> · offer · incl. of all taxes · {chosen.in_stock} nearby</span>
          : <span className="text-sm font-normal text-muted-foreground">MRP, incl. of all taxes · {chosen.in_stock} nearby</span>}</p>}
        <div className="flex items-center gap-3">
          <Button variant="outline" onClick={() => setQty(Math.max(1, qty - 1))} aria-label="One less">−</Button><span aria-label="Quantity">{qty}</span>
          <Button variant="outline" onClick={() => setQty(qty + 1)} aria-label="One more">+</Button>
        </div>
        <Button disabled={!chosen} onClick={add}>Add to cart</Button>
        {msg && <Notice tone={msg.startsWith('Added') ? 'success' : 'danger'}>{msg}</Notice>}
        {msg?.startsWith('Added') && <Button variant="outline" onClick={() => router.push('/cart')}>Go to cart</Button>}
      </CardContent></Card>
    </Frame>
  );
}
