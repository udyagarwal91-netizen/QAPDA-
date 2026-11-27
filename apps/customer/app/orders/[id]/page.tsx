'use client';
import { useParams } from 'next/navigation';
import { useCallback, useEffect, useState } from 'react';
import { addReturnPhotos, cancelOrder, rateOrder, requestReturn, returnPhotoPath, RETURN_STATUS, STATUS_LABEL, type CustomerOrder, type CustomerReturn } from '@qapda/b2c';
import { formatINR } from '@qapda/ledger';
import { rupeesInWords } from '@qapda/pos';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, Input, Notice } from '@qapda/ui';
import { Frame } from '../../../lib/frame';

const STEPS = ['placed', 'accepted', 'packed', 'out_for_delivery', 'delivered'] as const;
const pct = (bps: number) => `${(bps / 200).toFixed(bps % 200 ? 1 : 0)}%`;

export default function Order() {
  const { id } = useParams<{ id: string }>();
  const [o, setO] = useState<CustomerOrder | null | undefined>(undefined);
  const [rets, setRets] = useState<CustomerReturn[]>([]);
  const [picking, setPicking] = useState(false);
  const [pick, setPick] = useState<string[]>([]);
  const [reason, setReason] = useState('');
  const [files, setFiles] = useState<File[]>([]);
  const [fb, setFb] = useState<{ rating: number; comment: string | null } | null | undefined>(undefined);
  const [stars, setStars] = useState(0);
  const [note, setNote] = useState('');
  const [bad, setBad] = useState<string[]>([]);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const load = useCallback(() => {
    void browserSupabase().schema('b2c').from('orders').select('*, order_lines(*)').eq('id', id).maybeSingle().then(({ data }) => setO((data as CustomerOrder | null) ?? null));
    void browserSupabase().schema('b2c').from('returns').select('*').eq('order_id', id).order('created_at').then(({ data }) => setRets((data ?? []) as CustomerReturn[]));
    void browserSupabase().schema('b2c').from('feedback').select('rating, comment').eq('order_id', id).maybeSingle().then(({ data }) => setFb((data as { rating: number; comment: string | null } | null) ?? null));
  }, [id]);
  useEffect(() => { load(); const t = setInterval(load, 10000); return () => clearInterval(t); }, [load]);
  if (o === undefined) return <Frame><p className="text-sm text-muted-foreground">Loading…</p></Frame>;
  if (o === null) return <Frame><Notice>Order not found.</Notice></Frame>;
  const at = STEPS.indexOf((o.status === 'ready_for_pickup' ? 'packed' : o.status === 'completed' || o.status === 'returned' ? 'delivered' : o.status) as (typeof STEPS)[number]);
  const kept = o.order_lines.filter((l) => !l.returned);
  const open = rets.some((r) => ['requested', 'approved', 'picked_up'].includes(r.status));
  const inWindow = o.status === 'delivered' && o.delivered_at && Date.now() - Date.parse(o.delivered_at) < 12 * 3600e3;
  const returnable = kept.filter((l) => !rets.some((r) => r.status !== 'rejected' && r.line_ids.includes(l.id)));
  async function sendReturn() {
    try {
      const sb = browserSupabase();
      const ret = await requestReturn(rpc(sb), o!.id, pick, reason);
      if (files.length) {
        const { data: u } = await sb.auth.getUser();
        const paths: string[] = [];
        for (const [i, f] of files.slice(0, 4).entries()) {
          const path = returnPhotoPath(u.user!.id, ret, i + 1, f.name);
          const { error } = await sb.storage.from('return-photos').upload(path, f, { contentType: f.type, upsert: false });
          if (error) throw new Error(`Photo ${i + 1} did not upload: ${error.message}`);
          paths.push(path);
        }
        await addReturnPhotos(rpc(sb), ret, paths);
      }
      setPicking(false); setPick([]); setReason(''); setFiles([]); setMsg({ tone: 'success', text: 'Return requested. QAPDA will check it and send someone to collect it.' }); load();
    }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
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
        {o.order_lines.map((l) => <p key={l.id} className="text-sm">{l.label} · {formatINR(l.price_paise)}{l.returned ? ' · returned, refunded' : ''}</p>)}
        <p className="text-sm">Delivery {o.delivery_fee_paise ? formatINR(o.delivery_fee_paise) : 'free'} · <b>Total {formatINR(o.total_paise)}</b> (paid){o.returned_paise ? ` · refunded ${formatINR(o.returned_paise)}` : ''}</p>
        <p className="text-sm text-muted-foreground">To: {o.address}</p>
        {o.status === 'placed' && <Button variant="outline" onClick={() => void cancelOrder(rpc(browserSupabase()), o.id, 'Cancelled by the customer').then(load).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))}>Cancel order (full refund)</Button>}
        {rets.map((r) => <Notice key={r.id} tone={r.status === 'rejected' ? 'danger' : 'info'}>{RETURN_STATUS[r.status]} · {formatINR(r.refund_paise)}{r.note ? ` — ${r.note}` : ''}</Notice>)}
        {inWindow && returnable.length > 0 && !open && !picking && <Button variant="outline" onClick={() => setPicking(true)}>Return items (within 12 hours)</Button>}
        {picking && (
          <div className="flex flex-col gap-2 rounded-md border border-border p-3">
            {returnable.map((l) => (
              <label key={l.id} className="flex items-center gap-2 text-sm">
                <input type="checkbox" checked={pick.includes(l.id)} onChange={() => setPick((p) => (p.includes(l.id) ? p.filter((x) => x !== l.id) : [...p, l.id]))} /> {l.label}
              </label>
            ))}
            <Input aria-label="Reason" placeholder="Why are you returning it?" value={reason} onChange={(e) => setReason(e.target.value)} />
            <label className="flex flex-col gap-1 text-sm">Photos of the item (up to 4)
              <input type="file" accept="image/jpeg,image/png,image/webp" multiple capture="environment"
                onChange={(e) => setFiles(Array.from(e.target.files ?? []).filter((f) => f.size <= 5 * 1024 * 1024).slice(0, 4))} />
            </label>
            {files.length > 0 && <p className="text-xs text-muted-foreground">{files.length} photo{files.length > 1 ? 's' : ''} ready (max 5 MB each)</p>}
            <Button disabled={!pick.length || !reason.trim() || !files.length} onClick={() => void sendReturn()}>Request return</Button>
          </div>
        )}
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      </CardContent></Card>
      {['delivered', 'completed', 'returned'].includes(o.status) && fb !== undefined && (
        <Card><CardContent className="flex flex-col gap-2 pt-6 text-sm">
          {fb ? <p>You rated this order {'★'.repeat(fb.rating)}{'☆'.repeat(5 - fb.rating)}{fb.comment ? ` — “${fb.comment}”` : ''}. Thank you.</p> : (<>
            <p className="font-semibold">How was your order?</p>
            <div className="flex gap-1" role="radiogroup" aria-label="Rating">
              {[1, 2, 3, 4, 5].map((n) => <button key={n} type="button" role="radio" aria-checked={stars === n} aria-label={`${n} star${n > 1 ? 's' : ''}`}
                className={`text-2xl ${n <= stars ? 'text-primary' : 'text-muted-foreground'}`} onClick={() => setStars(n)}>★</button>)}
            </div>
            {o.order_lines.map((l) => <label key={l.id} className="flex items-center gap-2"><input type="checkbox" checked={bad.includes(l.id)}
              onChange={() => setBad((b) => (b.includes(l.id) ? b.filter((x) => x !== l.id) : [...b, l.id]))} /> Problem with {l.label}</label>)}
            <Input aria-label="Comment" placeholder={bad.length ? 'What was wrong?' : 'Anything to add? (optional)'} value={note} onChange={(e) => setNote(e.target.value)} />
            <Button disabled={!stars || (bad.length > 0 && note.trim().length < 5)} onClick={() => void rateOrder(rpc(browserSupabase()), o.id, stars, note, bad)
              .then(() => setFb({ rating: stars, comment: note.trim() || null })).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))}>Send rating</Button>
          </>)}
        </CardContent></Card>
      )}
      {o.invoice_no && o.seller && (
        <Card><CardContent className="flex flex-col gap-1 pt-6 text-sm">
          <p className="font-semibold">{o.seller.trade_name}</p>
          {o.seller.address && <p className="text-muted-foreground">{o.seller.address}</p>}
          <p>GSTIN {o.seller.gstin} · State code {o.seller.state_code}</p>
          <p className="font-semibold">TAX INVOICE {o.invoice_no} · {o.delivered_at ? new Date(o.delivered_at).toLocaleDateString('en-IN', { dateStyle: 'medium' }) : ''}</p>
          {o.order_lines.filter((l) => l.taxable_paise != null).map((l) => (
            <p key={l.id}>{l.label} · HSN {l.hsn} · taxable {formatINR(l.taxable_paise!)} + CGST {pct(l.gst_bps!)} {formatINR(l.cgst_paise!)} + SGST {pct(l.gst_bps!)} {formatINR(l.sgst_paise!)} = {formatINR(l.price_paise)}</p>
          ))}
          <p className="font-semibold">Goods {formatINR(o.order_lines.filter((l) => l.taxable_paise != null).reduce((a, l) => a + l.price_paise, 0))} · {rupeesInWords(o.order_lines.filter((l) => l.taxable_paise != null).reduce((a, l) => a + l.price_paise, 0))}</p>
          {rets.filter((r) => r.credit_note_no).map((r) => <p key={r.id}>Credit note {r.credit_note_no}: {formatINR(r.refund_paise)}</p>)}
          <Button variant="outline" onClick={() => window.print()}>Print invoice</Button>
        </CardContent></Card>
      )}
    </Frame>
  );
}
