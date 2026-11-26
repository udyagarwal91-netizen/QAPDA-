'use client';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { A4_24, issueStickers, ROLL_50x25, stickerSheetPdf, voidPiece, type StickerItem } from '@qapda/inventory-qr';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice, Select } from '@qapda/ui';
import { downloadPdf } from '../../lib/scanner';

export interface StickerProduct { id: string; name: string; base_code: string; skus: Array<{ id: string; code: string; colour: string | null; size: string; mrp_paise: number; mrp_status: string }> }

export function StickerPrinter({ products }: { products: StickerProduct[] }) {
  const [pid, setPid] = useState(products[0]?.id ?? '');
  const [qty, setQty] = useState<Record<string, string>>({});
  const [layout, setLayout] = useState<'roll' | 'a4'>('roll');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const [voidSerial, setVoidSerial] = useState('');
  const [voidReason, setVoidReason] = useState('');
  const p = products.find((x) => x.id === pid);
  const total = p ? p.skus.reduce((a, k) => a + (Number(qty[k.id]) || 0), 0) : 0;

  async function print() {
    if (!p || !total) return;
    if (total > 2000) return setMsg({ tone: 'danger', text: 'Print at most 2,000 stickers at a time.' });
    setBusy(true); setMsg(null);
    try {
      const c = rpc(browserSupabase());
      const items: StickerItem[] = [];
      for (const k of p.skus) {
        const n = Number(qty[k.id]) || 0;
        if (!n) continue;
        const serials = await issueStickers(c, k.id, n);
        for (const serial of serials) items.push({ serial, mrpPaise: k.mrp_paise, skuCode: k.code, size: k.size, ...(k.colour ? { colour: k.colour } : {}) });
      }
      downloadPdf(await stickerSheetPdf(items, layout === 'roll' ? ROLL_50x25 : A4_24), `${p.base_code}-stickers-${new Date().toISOString().slice(0, 10)}.pdf`);
      setQty({});
      setMsg({ tone: 'success', text: `${items.length} stickers issued and downloaded. Print them on ${layout === 'roll' ? 'your 50 × 25 mm label roll' : 'A4 label sheets (24 per sheet)'}.` });
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  }

  async function doVoid() {
    setMsg(null);
    try { await voidPiece(rpc(browserSupabase()), voidSerial.trim().toUpperCase().replace(/[\s-]/g, ''), voidReason.trim() || 'damaged sticker'); setMsg({ tone: 'success', text: `${voidSerial} voided. Print a new sticker for the piece.` }); setVoidSerial(''); setVoidReason(''); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }

  if (!products.length) return <Notice>No SKU has a QAPDA-approved MRP yet. Stickers can be printed once QAPDA approves the MRPs.</Notice>;
  return (
    <>
      <Card>
        <CardHeader><CardTitle>Print stickers</CardTitle><CardDescription>Choose a product and how many stickers for each size and colour.</CardDescription></CardHeader>
        <CardContent className="flex flex-col gap-4">
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Product"><Select value={pid} onChange={(e) => { setPid(e.target.value); setQty({}); }}>{products.map((x) => <option key={x.id} value={x.id}>{x.name}</option>)}</Select></Field>
            <Field label="Label stock"><Select value={layout} onChange={(e) => setLayout(e.target.value as 'roll' | 'a4')}><option value="roll">Thermal roll 50 × 25 mm</option><option value="a4">A4 sheet, 24 labels</option></Select></Field>
          </div>
          {p && (
            <table className="w-full text-sm">
              <thead className="text-left text-muted-foreground"><tr><th className="py-1 font-medium">SKU</th><th className="py-1 font-medium">MRP</th><th className="py-1 font-medium">Stickers</th></tr></thead>
              <tbody>{p.skus.map((k) => (
                <tr key={k.id} className="border-t border-border">
                  <td className="py-1.5 font-mono">{k.code}</td>
                  <td className="py-1.5">₹{(k.mrp_paise / 100).toLocaleString('en-IN')}</td>
                  <td className="py-1.5"><Input aria-label={`Stickers for ${k.code}`} className="h-9 w-24" inputMode="numeric" value={qty[k.id] ?? ''} onChange={(e) => setQty({ ...qty, [k.id]: e.target.value.replace(/\D/g, '') })} /></td>
                </tr>))}</tbody>
            </table>
          )}
          <div><Button disabled={busy || !total} onClick={() => void print()}>{busy ? 'Making stickers…' : `Print ${total || ''} stickers`}</Button></div>
          {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        </CardContent>
      </Card>
      <Card>
        <CardHeader><CardTitle>Damaged sticker</CardTitle><CardDescription>Void the old serial (it can never be used again), then print a new sticker for that piece. Only pieces not yet in a box.</CardDescription></CardHeader>
        <CardContent className="grid gap-3 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
          <Field label="Serial on the damaged sticker"><Input className="font-mono" value={voidSerial} onChange={(e) => setVoidSerial(e.target.value)} /></Field>
          <Field label="Reason"><Input value={voidReason} onChange={(e) => setVoidReason(e.target.value)} placeholder="torn, unreadable…" /></Field>
          <Button variant="outline" disabled={!voidSerial.trim()} onClick={() => void doVoid()}>Void serial</Button>
        </CardContent>
      </Card>
    </>
  );
}
