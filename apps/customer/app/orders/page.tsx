'use client';
import Link from 'next/link';
import { useEffect, useState } from 'react';
import { STATUS_LABEL, type CustomerOrder } from '@qapda/b2c';
import { formatINR } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Notice } from '@qapda/ui';
import { Frame } from '../../lib/frame';

export default function Orders() {
  const [rows, setRows] = useState<CustomerOrder[] | null>(null);
  useEffect(() => {
    void browserSupabase().auth.getUser().then(({ data }) => {
      if (!data.user) return setRows([]);
      void browserSupabase().schema('b2c').from('orders').select('*, order_lines(*)').eq('customer_id', data.user.id).order('created_at', { ascending: false })
        .then(({ data: d }) => setRows((d ?? []) as CustomerOrder[]));
    });
  }, []);
  return (
    <Frame title="My orders">
      {rows === null ? <p className="text-sm text-muted-foreground">Loading…</p> : rows.length === 0 ? <Notice>No orders yet.</Notice> : rows.map((o) => (
        <Link key={o.id} href={`/orders/${o.id}`} className="rounded-lg border border-border bg-card p-3 text-sm">
          <p className="font-medium">{formatINR(o.total_paise)} · {o.order_lines.length} item{o.order_lines.length > 1 ? 's' : ''}</p>
          <p className="text-muted-foreground">{STATUS_LABEL[o.status]} · {new Date(o.created_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' })}</p>
        </Link>
      ))}
    </Frame>
  );
}
