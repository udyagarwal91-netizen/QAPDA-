'use client';
/** A shop's own product (PRD 4.3): sold by that shop at its own price. */
import { useParams, useRouter } from 'next/navigation';
import { useEffect, useState } from 'react';
import { nearbyOwn, type NearbyOwn } from '@qapda/b2c';
import { formatINR } from '@qapda/ledger';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, Notice } from '@qapda/ui';
import { Frame } from '../../../lib/frame';
import { getCart, getSpot, setCart } from '../../../lib/store';

export default function Item() {
  const { id } = useParams<{ id: string }>();
  const router = useRouter();
  const [it, setIt] = useState<NearbyOwn | null | undefined>(undefined);
  const [qty, setQty] = useState(1);
  const [msg, setMsg] = useState<string | null>(null);
  useEffect(() => {
    const s = getSpot(); if (!s) { router.replace('/shop'); return; }
    nearbyOwn(rpc(browserSupabase()), s.lat, s.lng).then((all) => setIt(all.find((x) => x.own_item_id === id) ?? null)).catch(() => setIt(null));
  }, [id, router]);
  if (it === undefined) return <Frame><p className="text-sm text-muted-foreground">Loading…</p></Frame>;
  if (it === null) return <Frame><Notice>Not available near you.</Notice></Frame>;
  function add() {
    const cart = getCart();
    if (cart.some((c) => c.shop && c.shop !== it!.shop_id)) { setMsg('Your cart has products from another shop. Order those first.'); return; }
    const have = cart.find((c) => c.own_item_id === it!.own_item_id);
    if ((have?.qty ?? 0) + qty > it!.in_stock) { setMsg(`Only ${it!.in_stock} in stock`); return; }
    if (have) have.qty += qty;
    else cart.push({ sku_id: '', own_item_id: it!.own_item_id, shop: it!.shop_id, qty, label: [it!.name, it!.colour, it!.size].filter(Boolean).join(' · '), price_paise: it!.price_paise, product_id: it!.own_item_id });
    setCart(cart); setMsg('Added to your cart.');
  }
  return (
    <Frame title={it.shop}>
      <h1 className="text-xl font-semibold">{[it.name, it.colour, it.size].filter(Boolean).join(' · ')}</h1>
      <Card><CardContent className="flex flex-col gap-3 pt-6">
        <p className="text-lg font-semibold">{formatINR(it.price_paise)} {it.mrp_paise ? <span className="text-sm font-normal text-muted-foreground line-through">{formatINR(it.mrp_paise)}</span> : null}</p>
        <p className="text-sm text-muted-foreground">Sold by {it.shop} · {it.in_stock} in stock · not returnable online</p>
        <div className="flex items-center gap-3">
          <Button variant="outline" onClick={() => setQty(Math.max(1, qty - 1))} aria-label="One less">−</Button><span>{qty}</span>
          <Button variant="outline" onClick={() => setQty(qty + 1)} aria-label="One more">+</Button>
        </div>
        <Button onClick={add}>Add to cart</Button>
        {msg && <Notice tone={msg.startsWith('Added') ? 'success' : 'danger'}>{msg}</Notice>}
        {msg?.startsWith('Added') && <Button variant="outline" onClick={() => router.push('/cart')}>Go to cart</Button>}
      </CardContent></Card>
    </Frame>
  );
}
