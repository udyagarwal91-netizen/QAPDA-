/**
 * GST invoice (tax invoice) issued by the shop to its customer — the shop is the seller in B2C (PRD 19.3).
 * Print it, or send it on WhatsApp. Returns: tick the pieces coming back → they go back to stock and a credit
 * note is issued; the shop refunds the customer in cash (decision 0012).
 */
import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Linking, Platform, View } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { PAY_LABEL, returnLines, rupeesInWords, type PayMethod } from '@qapda/pos';
import { rpc, supabase } from '../../src/supabase';
import { Brand, Button, Card, Choice, Field, Notice, P, Screen } from '../../src/ui';

interface Line { id: string; qty: number; own_item_id: string | null; piece_serial: string | null; label: string; hsn: string; gst_bps: number; price_paise: number; taxable_paise: number; cgst_paise: number; sgst_paise: number; return_id: string | null }
interface Sale {
  id: string; invoice_no: string | null; method: PayMethod; status: string; total_paise: number; taxable_paise: number; tax_paise: number; completed_at: string | null;
  seller: { name: string; trade_name: string; gstin: string; address: string | null; state_code: string };
  customers: { phone: string } | null; sale_lines: Line[]; returns: Array<{ credit_note_no: string; amount_paise: number; created_at: string; reason: string | null }>;
}
const pct = (bps: number) => `${(bps / 100).toFixed(bps % 100 ? 1 : 0)}%`;

export default function Invoice() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const [s, setS] = useState<Sale | null | undefined>(undefined);
  const [picking, setPicking] = useState(false);
  const [pick, setPick] = useState<string[]>([]);
  const [reason, setReason] = useState('');
  const [msg, setMsg] = useState<{ tone: 'danger' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const load = useCallback(() => {
    void supabase.schema('pos').from('sales')
      .select('id, invoice_no, method, status, total_paise, taxable_paise, tax_paise, completed_at, seller, customers(phone), sale_lines(id, qty, own_item_id, piece_serial, label, hsn, gst_bps, price_paise, taxable_paise, cgst_paise, sgst_paise, return_id), returns(credit_note_no, amount_paise, created_at, reason)')
      .eq('id', id).maybeSingle().then(({ data }) => setS((data as Sale | null) ?? null));
  }, [id]);
  useFocusEffect(load);

  if (s === undefined) return <Screen><Brand subtitle="Invoice" /><Card><P muted>Loading…</P></Card></Screen>;
  if (s === null || s.status !== 'completed') return <Screen><Brand subtitle="Invoice" /><Card><P muted>Invoice not found.</P></Card><Button title="Back" variant="ghost" onPress={() => router.replace('/sales')} /></Screen>;
  const when = new Date(s.completed_at!).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Asia/Kolkata' });
  const open = s.sale_lines.filter((l) => !l.return_id);

  const share = () => {
    const text = [`${s.seller.trade_name} — Tax invoice ${s.invoice_no}`, when,
      ...s.sale_lines.map((l) => `${l.label}${l.qty > 1 ? ` × ${l.qty}` : ''}: ${formatINR(l.price_paise)}`), `Total ${formatINR(s.total_paise)} (incl. GST) · ${PAY_LABEL[s.method]}`,
      `GSTIN ${s.seller.gstin}`, 'Thank you!'].join('\n');
    const to = s.customers?.phone ?? '';
    void Linking.openURL(`https://wa.me/${to}?text=${encodeURIComponent(text)}`);
  };

  async function doReturn() {
    const amt = s!.sale_lines.filter((l) => pick.includes(l.id)).reduce((a, l) => a + l.price_paise, 0);
    if (Platform.OS === 'web' && !window.confirm(`Take back ${pick.length} line(s) and give the customer ${formatINR(amt)} in cash?`)) return;
    setBusy(true); setMsg(null);
    try {
      const r = await returnLines(rpc(), s!.id, pick, reason.trim() || undefined);
      setMsg({ tone: 'success', text: `Credit note ${r.credit_note_no}: give the customer ${formatINR(r.amount_paise)} in cash. The pieces are back in your stock.` });
      setPicking(false); setPick([]); setReason(''); load();
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle="Tax invoice" />
      <Card>
        <P size={20} bold>{s.seller.trade_name}</P>
        {s.seller.name !== s.seller.trade_name ? <P>{s.seller.name}</P> : null}
        {s.seller.address ? <P muted>{s.seller.address}</P> : null}
        <P>GSTIN {s.seller.gstin} · State code {s.seller.state_code}</P>
        <P bold>TAX INVOICE {s.invoice_no}</P>
        <P muted>{when} · Place of supply: within the state{s.customers ? ` · Customer +${s.customers.phone.slice(0, 2)} ${s.customers.phone.slice(2)}` : ''}</P>
        {s.sale_lines.map((l) => (
          <View key={l.id} style={{ gap: 2, opacity: l.return_id ? 0.5 : 1 }}>
            <P bold>{l.label}{l.return_id ? ' (returned)' : ''}</P>
            <P muted size={13}>HSN {l.hsn} · {l.piece_serial ? `Piece ${l.piece_serial}` : 'Own product'} · Qty {l.qty}{l.qty > 1 ? ` × ${formatINR(l.price_paise / l.qty)}` : ''}</P>
            <P size={14}>Taxable {formatINR(l.taxable_paise)} + CGST {pct(l.gst_bps / 2)} {formatINR(l.cgst_paise)} + SGST {pct(l.gst_bps / 2)} {formatINR(l.sgst_paise)} = <P bold>{formatINR(l.price_paise)}</P></P>
          </View>
        ))}
        <P>Taxable value {formatINR(s.taxable_paise)} · GST {formatINR(s.tax_paise)}</P>
        <P size={24} bold>Total {formatINR(s.total_paise)}</P>
        <P muted size={13}>{rupeesInWords(s.total_paise)} · Paid by {PAY_LABEL[s.method]}</P>
        {s.returns.map((r) => <Notice key={r.credit_note_no}>Credit note {r.credit_note_no}: {formatINR(r.amount_paise)} refunded in cash{r.reason ? ` (${r.reason})` : ''}</Notice>)}
      </Card>
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      {Platform.OS === 'web' ? <Button title="Print" onPress={() => window.print()} /> : null}
      <Button title={s.customers ? 'Send on WhatsApp' : 'Share on WhatsApp'} variant="outline" onPress={share} />
      {open.length > 0 && !picking ? <Button title="Customer is returning pieces" variant="outline" onPress={() => setPicking(true)} /> : null}
      {picking ? (
        <Card title="Which pieces are coming back?">
          {open.map((l) => <Choice key={l.id} label={`${l.label}${l.qty > 1 ? ` × ${l.qty}` : ''}`} detail={`${formatINR(l.price_paise)} · ${l.piece_serial ?? 'own product'}`} selected={pick.includes(l.id)}
            onPress={() => setPick((p) => (p.includes(l.id) ? p.filter((x) => x !== l.id) : [...p, l.id]))} />)}
          <Field label="Reason (optional)" value={reason} onChangeText={setReason} />
          <Button title={pick.length ? `Take back ${pick.length} line(s)` : 'Choose what is coming back'} busy={busy} disabled={!pick.length} onPress={() => void doReturn()} />
          <Button title="Cancel" variant="ghost" onPress={() => { setPicking(false); setPick([]); }} />
        </Card>
      ) : null}
      <Button title="New bill" variant="outline" onPress={() => router.replace('/sell')} />
      <Button title="Today's sales" variant="ghost" onPress={() => router.replace('/sales')} />
    </Screen>
  );
}
