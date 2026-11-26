'use client';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { cancelOrder, STATUS_LABEL, type CustomerOrder } from '@qapda/b2c';
import { formatINR } from '@qapda/ledger';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, Notice } from '@qapda/ui';
import { Frame } from '../../../lib/frame';

const STEPS = ['placed', 'accepted', 'packed', 'out_for_delivery', 'delivered'] as const;

export default function Order() {
  const { id } = useParams<{ id: string }>();
  const [o, setO] = useState<CustomerOrder | null | undefined>(undefined);
  const [err, setErr] = useState<string | null>(null);
  const load = useCallback(() => {
    void browserSupabase().schema('b2c').from('orders').select('*, order_lines(*)').eq('id', id).maybeSingle().then(({ data }) => setO((data as CustomerOrder | null) ?? null));
  }, [id]);
  useEffect(() => { load(); const t = setInterval(load, 10000); return () => clearInterval(t); }, [load]);
  if (o === undefined) return <Frame><p className="text-sm text-muted-foreground">Loading…</p></Frame>;
  if (o === null) return <Frame><Notice>Order not found.</Notice></Frame>;
  const at = STEPS.indexOf((o.status === 'ready_for_pickup' ? 'packed' : o.status === 'completed' ? 'delivered' : o.status) as (typeof STEPS)[number]);
  return (
    <Frame title="Your order">
      <Card><CardContent className="flex flex-col gap-3 pt-6">
        <p className="text-lg font-semibold">{STATUS_LABEL[o.status]}</p>
        {o.status !== 'cancelled' && (
          <ol className="flex flex-col gap-1 text-sm">
            {STEPS.map((s, i) => <li key={s} className={i <= at ? 'font-medium' : 'text-muted-foreground'}>{i <= at ? '✓' : '○'} {STATUS_LABEL[s]}</li>)}
          </ol>
        )}
        {['placed', 'accepted', 'packed', 'ready_for_pickup', 'out_for_delivery'].includes(o.status) && (
          <Notice tone="warning">Delivery code: <b className="text-lg tracking-widest">{o.otp}</b> — tell it to the delivery person only when you have your order.</Notice>
        )}
        {o.order_lines.map((l) => <p key={l.id} className="text-sm">{l.label} · {formatINR(l.price_paise)}</p>)}
        <p className="text-sm">Delivery {o.delivery_fee_paise ? formatINR(o.delivery_fee_paise) : 'free'} · <b>Total {formatINR(o.total_paise)}</b> (paid)</p>
        <p className="text-sm text-muted-foreground">To: {o.address}</p>
        {o.status === 'placed' && <Button variant="outline" onClick={() => void cancelOrder(rpc(browserSupabase()), o.id, 'Cancelled by the customer').then(load).catch((e: Error) => setErr(e.message))}>Cancel order (full refund)</Button>}
        {err && <Notice tone="danger">{err}</Notice>}
      </CardContent></Card>
    </Frame>
  );
}
