'use client';
import { useEffect, useMemo, useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { boxLabelPdf, checkBox, newSerial, parseScan, printedSerial } from '@qapda/inventory-qr';
import { dispatchSubOrder, sealBox } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Badge, Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Notice, cn } from '@qapda/ui';
import { downloadPdf, Scanner } from '../../../../lib/scanner';

export interface PackLine { id: string; unit_code: string; unit_name: string | null; product_name: string; boxes: number; pieces_per_box: number;
  contents: Array<{ sku_id: string; code: string; colour: string | null; size: string; qty: number }>; packed?: number }
interface Scanned { serial: string; sku: string; problem?: string }

export function PackingStation({ subId, brandName, shopName, shopAddress, totalBoxes, lines: initial }: {
  subId: string; brandName: string; shopName: string; shopAddress: string | null; totalBoxes: number; lines: PackLine[] }) {
  const [lines, setLines] = useState(initial);
  const [lineId, setLineId] = useState(initial.find((l) => (l.packed ?? 0) < l.boxes)?.id ?? initial[0]?.id ?? '');
  // The box label serial is made only in the browser (never during server rendering), once per box.
  const [box, setBox] = useState('');
  useEffect(() => { setBox(newSerial()); }, []);
  const [scanned, setScanned] = useState<Scanned[]>([]);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger' | 'warning'; text: string } | null>(null);
  const line = lines.find((l) => l.id === lineId);
  const packedTotal = lines.reduce((a, l) => a + (l.packed ?? 0), 0);
  const allPacked = lines.every((l) => (l.packed ?? 0) >= l.boxes);

  const required = useMemo(() => Object.fromEntries((line?.contents ?? []).map((c) => [c.code, c.qty])), [line]);
  const result = checkBox(required, scanned.filter((s) => !s.problem).map(({ serial, sku }) => ({ serial, sku })));
  const problems = scanned.filter((s) => s.problem);
  const ready = !!box && result.ok && problems.length === 0 && scanned.length > 0;

  async function onScan(text: string) {
    setMsg(null);
    const p = parseScan(text);
    if (!p) return setMsg({ tone: 'danger', text: `"${text}" is not a QAPDA sticker` });
    if (p.type === 'box') return setMsg({ tone: 'warning', text: 'That is a box label. Scan the pieces.' });
    if (scanned.some((s) => s.serial === p.serial)) {
      setScanned([...scanned, { serial: p.serial, sku: '', problem: 'Scanned twice — take it out' }]);
      return;
    }
    const { data } = await browserSupabase().schema('inventory').from('pieces').select('serial, sku_id, status').eq('serial', p.serial).maybeSingle<{ serial: string; sku_id: string; status: string }>();
    const code = line?.contents.find((c) => c.sku_id === data?.sku_id)?.code;
    const problem = !data ? 'Not one of your stickers' : data.status !== 'printed' ? `Already ${data.status} — cannot go in this box` : !code ? 'Wrong size or colour for this box' : undefined;
    setScanned((s) => [...s, { serial: p.serial, sku: code ?? '?', ...(problem ? { problem } : {}) }]);
  }

  async function seal() {
    if (!line) return;
    setBusy(true); setMsg(null);
    try {
      const pieces = scanned.map((s) => s.serial);
      const no = await sealBox(rpc(browserSupabase()), subId, line.id, box, pieces);
      downloadPdf(await boxLabelPdf([{ serial: box, boxNo: no, boxCount: totalBoxes, orderRef: subId.slice(0, 8).toUpperCase(), fromName: brandName, toName: shopName, ...(shopAddress ? { toAddress: shopAddress } : {}), pieceSerials: pieces }]), `box-${no}-of-${totalBoxes}-${box}.pdf`);
      const next = lines.map((l) => (l.id === line.id ? { ...l, packed: (l.packed ?? 0) + 1 } : l));
      setLines(next);
      if ((next.find((l) => l.id === line.id)?.packed ?? 0) >= line.boxes) setLineId(next.find((l) => (l.packed ?? 0) < l.boxes)?.id ?? line.id);
      setScanned([]); setBox(newSerial());
      setMsg({ tone: 'success', text: `Box ${no} of ${totalBoxes} sealed. Its label is downloading — stick it on the box.` });
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  }

  async function dispatch() {
    setBusy(true); setMsg(null);
    try { await dispatchSubOrder(rpc(browserSupabase()), subId); window.location.assign(`/orders/${subId}?dispatched=1`); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); setBusy(false); }
  }

  return (
    <>
      <Card>
        <CardHeader><CardTitle>{packedTotal} of {totalBoxes} boxes sealed</CardTitle><CardDescription>Choose the line you are packing.</CardDescription></CardHeader>
        <CardContent className="flex flex-col gap-2">
          {lines.map((l) => (
            <button key={l.id} type="button" onClick={() => { setLineId(l.id); setScanned([]); setMsg(null); }} aria-pressed={l.id === lineId}
              className={cn('flex flex-wrap items-center justify-between gap-2 rounded-md border p-3 text-left text-sm', l.id === lineId ? 'border-primary bg-accent' : 'border-border hover:bg-muted')}>
              <span><strong>{l.product_name}</strong> — {l.unit_name ?? l.unit_code}<span className="block text-muted-foreground">Each box: {l.contents.map((c) => `${c.code} × ${c.qty}`).join(', ')}</span></span>
              <Badge tone={(l.packed ?? 0) >= l.boxes ? 'success' : 'warning'}>{l.packed ?? 0} / {l.boxes} boxes</Badge>
            </button>
          ))}
        </CardContent>
      </Card>
      {!allPacked && line && (line.packed ?? 0) < line.boxes && (
        <Card>
          <CardHeader>
            <CardTitle>Box {packedTotal + 1} — label <span className="font-mono">{box ? printedSerial(box) : '…'}</span></CardTitle>
            <CardDescription>Scan each piece’s sticker. The box must hold exactly: {line.contents.map((c) => `${c.code} × ${c.qty}`).join(', ')}.</CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-4">
            <Scanner onScan={(t) => void onScan(t)} label="Scan a piece or type its serial" />
            <div className="grid gap-2 text-sm sm:grid-cols-2">
              {line.contents.map((c) => {
                const got = scanned.filter((s) => s.sku === c.code && !s.problem).length;
                return <div key={c.code} className={cn('flex justify-between rounded-md border px-3 py-2', got === c.qty ? 'border-success text-success' : got > c.qty ? 'border-danger text-danger' : 'border-border')}><span className="font-mono">{c.code}</span><span>{got} / {c.qty}</span></div>;
              })}
            </div>
            {(Object.keys(result.short).length > 0 || Object.keys(result.over).length > 0 || problems.length > 0) && (
              <ul className="space-y-1 text-sm">
                {Object.entries(result.short).map(([k, n]) => <li key={'s' + k} className="text-warning">Short: {n} × {k}</li>)}
                {Object.entries(result.over).map(([k, n]) => <li key={'o' + k} className="text-danger">Over: {n} × {k} — take out</li>)}
                {problems.map((p, i) => <li key={'p' + i} className="text-danger"><span className="font-mono">{printedSerial(p.serial)}</span>: {p.problem}</li>)}
              </ul>
            )}
            <div className="flex flex-wrap gap-2">
              <Button disabled={!ready || busy} onClick={() => void seal()}>{busy ? 'Sealing…' : 'Seal box and print label'}</Button>
              {scanned.length > 0 && <Button variant="ghost" onClick={() => setScanned([])}>Empty the box and start again</Button>}
            </div>
          </CardContent>
        </Card>
      )}
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {allPacked && (
        <Card>
          <CardHeader><CardTitle>All {totalBoxes} boxes are sealed</CardTitle><CardDescription>Hand them to the courier with their labels, then mark the order dispatched. Forward freight is paid by QAPDA.</CardDescription></CardHeader>
          <CardContent><Button disabled={busy} onClick={() => void dispatch()}>Mark dispatched</Button></CardContent>
        </Card>
      )}
    </>
  );
}
