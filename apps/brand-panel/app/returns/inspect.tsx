'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { parseScan } from '@qapda/inventory-qr';
import { inspectReturn } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button, Notice } from '@qapda/ui';
import { Scanner } from '../../lib/scanner';

/** Scan each piece in the arrived box; then confirm. Pieces not scanned are reported missing. */
export function InspectReturn({ returnId, pieces }: { returnId: string; pieces: string[] }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [found, setFound] = useState<string[]>([]);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger' | 'warning'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const missing = pieces.filter((p) => !found.includes(p));

  function onScan(text: string) {
    const c = parseScan(text);
    if (!c || c.type !== 'piece') return setMsg({ tone: 'danger', text: 'Scan the QR sticker on a piece.' });
    if (!pieces.includes(c.serial)) return setMsg({ tone: 'danger', text: `${c.serial} was not packed in this box — keep it aside and tell QAPDA.` });
    if (found.includes(c.serial)) return setMsg({ tone: 'warning', text: `${c.serial} already scanned.` });
    setFound((f) => [...f, c.serial]); setMsg({ tone: 'success', text: `${c.serial} ✓` });
  }
  async function confirm() {
    if (missing.length && !window.confirm(`${missing.length} piece(s) not found. They will be reported missing to QAPDA. Confirm?`)) return;
    setBusy(true); setMsg(null);
    try {
      const r = await inspectReturn(rpc(browserSupabase()), returnId, found);
      setMsg({ tone: 'success', text: `${r.found.length} piece(s) back in your stock${r.missing.length ? `; ${r.missing.length} reported missing` : ''}.` });
      router.refresh();
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  }
  if (!open) return <div className="mt-2"><Button onClick={() => setOpen(true)}>Box arrived — check it</Button></div>;
  return (
    <div className="mt-3 flex flex-col gap-3">
      <Scanner onScan={onScan} label="Scan a piece from the box" />
      <p className="text-sm">{found.length} of {pieces.length} scanned{missing.length ? ` · not yet: ${missing.join(' ')}` : ' · all here'}</p>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      <div className="flex gap-2">
        <Button onClick={() => void confirm()} disabled={busy}>{missing.length ? `Confirm — ${missing.length} missing` : 'Confirm — all here'}</Button>
        <Button variant="ghost" onClick={() => setOpen(false)}>Close</Button>
      </div>
    </div>
  );
}
