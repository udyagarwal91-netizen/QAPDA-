/** Today's sales: every bill with its invoice number, totals by cash and digital (digital money comes from QAPDA weekly). */
import { router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { PAY_LABEL, type OfflineBill, type PayMethod, type SyncResult } from '@qapda/pos';
import { queued, sentBills } from '../src/offline';
import { supabase } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen, useTheme } from '../src/ui';

interface Sale { id: string; invoice_no: string | null; method: PayMethod; status: string; total_paise: number; created_at: string; sale_lines: Array<{ return_id: string | null; price_paise: number }> }

export default function Sales() {
  const t = useTheme();
  const [sales, setSales] = useState<Sale[] | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [off, setOff] = useState<{ waiting: OfflineBill[]; sent: Array<OfflineBill & { result: SyncResult; sent_at: string }> }>({ waiting: [], sent: [] });
  useFocusEffect(useCallback(() => {
    void Promise.all([queued(), sentBills()]).then(([waiting, sent]) => setOff({ waiting, sent: sent.slice(0, 20) }));
    const start = new Date(); start.setHours(0, 0, 0, 0);
    void supabase.schema('pos').from('sales').select('id, invoice_no, method, status, total_paise, created_at, sale_lines(return_id, price_paise)')
      .gte('created_at', start.toISOString()).order('created_at', { ascending: false })
      .then(({ data, error }) => { if (error) setErr(error.message); setSales((data ?? []) as Sale[]); });
  }, []));

  const done = (sales ?? []).filter((s) => s.status === 'completed');
  const net = (s: Sale) => s.total_paise - s.sale_lines.filter((l) => l.return_id).reduce((a, l) => a + l.price_paise, 0);
  const cash = done.filter((s) => s.method === 'cash').reduce((a, s) => a + net(s), 0);
  const digital = done.filter((s) => s.method !== 'cash').reduce((a, s) => a + net(s), 0);

  return (
    <Screen>
      <Brand subtitle="Today's sales" />
      {err ? <Notice tone="danger">{err}</Notice> : null}
      <Card title={`${formatINR(cash + digital)} today`} tone="accent">
        <P>Cash in the drawer: <P bold>{formatINR(cash)}</P></P>
        <P>UPI and card (paid by QAPDA weekly, less gateway fee): <P bold>{formatINR(digital)}</P></P>
        <P muted size={13}>After returns. {done.length} bill{done.length === 1 ? '' : 's'}.</P>
      </Card>
      {sales === null ? <Card><P muted>Loading…</P></Card> : sales.length === 0 ? <Card><P muted>No bills yet today.</P></Card> : (
        <Card title="Bills">
          {sales.map((s) => (
            <Pressable key={s.id} accessibilityRole="button" accessibilityLabel={`Bill ${s.invoice_no ?? s.status}`} disabled={s.status !== 'completed'}
              onPress={() => router.push(`/invoice/${s.id}`)} style={{ borderTopWidth: 1, borderColor: t.border, paddingVertical: 10 }}>
              <P bold>{s.invoice_no ?? (s.status === 'cancelled' ? 'Cancelled bill' : 'Waiting for payment')} · {formatINR(s.total_paise)}</P>
              <P muted size={14}>{new Date(s.created_at).toLocaleTimeString('en-IN', { timeStyle: 'short', timeZone: 'Asia/Kolkata' })} · {PAY_LABEL[s.method]}
                {s.sale_lines.some((l) => l.return_id) ? ' · has returns' : ''}</P>
            </Pressable>
          ))}
        </Card>
      )}
      {off.waiting.length || off.sent.length ? (
        <Card title="Bills made without internet">
          {off.waiting.map((b) => <P key={b.ref} size={14}>{b.ref} · {formatINR(b.total_paise)} · <P bold>waiting to be sent</P></P>)}
          {off.sent.map((b) => <P key={b.ref} size={14}>{b.ref} · {formatINR(b.total_paise)} · {b.result.status === 'synced'
            ? `invoice ${b.result.invoice_no ?? '—'}${b.result.differs ? ' (price changed — QAPDA will check)' : ''}`
            : <P bold>not recorded: {b.result.reason} — QAPDA will contact you</P>}</P>)}
        </Card>
      ) : null}
      <Button title="New bill" onPress={() => router.push('/sell')} />
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
