'use client';
/** Products in stock at shops near the customer (PRD 5.1). Location from the phone, or a test location. */
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { nearby, nearbyOwn, type NearbyOwn, type NearbyProduct } from '@qapda/b2c';
import { countViews, sponsored } from '@qapda/engage';
import { formatINR } from '@qapda/ledger';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, Notice } from '@qapda/ui';
import { Frame } from '../../lib/frame';
import { getSpot, imageUrl, locate, setSpot, testSpot, type Spot } from '../../lib/store';

export default function Shop() {
  const [spot, setS] = useState<Spot | null>(null);
  const [items, setItems] = useState<NearbyProduct[] | null>(null);
  const [ads, setAds] = useState<Map<string, string>>(new Map());   // product → campaign (sponsored today)
  const [err, setErr] = useState<string | null>(null);
  const [own, setOwn] = useState<NearbyOwn[]>([]);
  useEffect(() => { setS(getSpot()); }, []);
  useEffect(() => {
    if (!items || !ads.size) return;
    const seen = items.map((p) => ads.get(p.product_id)).filter((x): x is string => !!x);
    void countViews(rpc(browserSupabase()), seen).catch(() => undefined);
  }, [items, ads]);
  useEffect(() => {
    if (!spot) return;
    setItems(null);
    nearby(rpc(browserSupabase()), spot.lat, spot.lng).then(setItems).catch((e: Error) => setErr(e.message));
    sponsored(rpc(browserSupabase()), 'customer').then((a) => setAds(new Map(a.map((x) => [x.product_id, x.campaign])))).catch(() => setAds(new Map()));
    nearbyOwn(rpc(browserSupabase()), spot.lat, spot.lng).then(setOwn).catch(() => setOwn([]));
  }, [spot]);
  const use = (s: Spot) => { setSpot(s); setS(s); setErr(null); };

  return (
    <Frame>
      <Card><CardContent className="flex flex-col gap-3 pt-6">
        <p className="text-sm">{spot ? <>Delivering to <b>{spot.label}</b> ({spot.lat.toFixed(4)}, {spot.lng.toFixed(4)})</> : 'Share your location to see what shops near you have.'}</p>
        <div className="flex flex-wrap gap-2">
          <Button onClick={() => locate().then(use).catch((e: Error) => setErr(e.message))}>Use my location</Button>
          <Button variant="outline" onClick={() => use(testSpot())}>Use test location</Button>
        </div>
        {err && <Notice tone="danger">{err}</Notice>}
      </CardContent></Card>
      {spot && items === null && <p className="text-sm text-muted-foreground">Looking in shops near you…</p>}
      {items && items.length === 0 && <Notice>No shop near you sells online yet. Try again soon.</Notice>}
      <div className="grid grid-cols-2 gap-3">
        {[...(items ?? [])].sort((a, b) => Number(ads.has(b.product_id)) - Number(ads.has(a.product_id))).map((p) => (
          <Link key={p.product_id} href={`/product/${p.product_id}`} className="rounded-lg border border-border bg-card p-2 hover:shadow">
            {imageUrl(p.image) ? (
              // eslint-disable-next-line @next/next/no-img-element
              <img src={imageUrl(p.image)!} alt={p.name} className="aspect-square w-full rounded-md object-cover" />
            ) : <div className="flex aspect-square w-full items-center justify-center rounded-md bg-muted text-xs text-muted-foreground">No photo</div>}
            <p className="mt-2 text-sm font-medium">{p.name}</p>
            <p className="text-xs text-muted-foreground">{p.brand}{ads.has(p.product_id) ? ' · Sponsored' : ''}</p>
            <p className="text-sm font-semibold">{formatINR(Math.min(...p.skus.map((s) => s.price_paise)))}
              {p.skus.some((s) => s.price_paise < s.mrp_paise) && <span className="ml-1 text-xs font-normal text-muted-foreground line-through">{formatINR(Math.min(...p.skus.map((s) => s.mrp_paise)))}</span>}</p>
            <p className={`text-xs ${p.in_stock ? 'text-success' : 'text-danger'}`}>{p.in_stock ? 'In stock nearby' : 'Out of stock'}</p>
          </Link>
        ))}
      </div>
      {own.length > 0 && <h2 className="mt-2 text-base font-semibold">From shops near you</h2>}
      <div className="grid grid-cols-2 gap-3">
        {own.map((o) => (
          <Link key={o.own_item_id} href={`/item/${o.own_item_id}`} className="rounded-lg border border-border bg-card p-2 hover:shadow">
            <div className="flex aspect-square w-full items-center justify-center rounded-md bg-muted text-xs text-muted-foreground">Shop product</div>
            <p className="mt-2 text-sm font-medium">{[o.name, o.colour, o.size].filter(Boolean).join(' · ')}</p>
            <p className="text-xs text-muted-foreground">Sold by {o.shop}</p>
            <p className="text-sm font-semibold">{formatINR(o.price_paise)}</p>
          </Link>
        ))}
      </div>
    </Frame>
  );
}
