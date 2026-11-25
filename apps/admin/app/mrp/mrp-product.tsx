'use client';
import { useState } from 'react';
import { brandShareBps, checkMrpDecision, decideMrp, formatBps, type CompetitorRef } from '@qapda/catalog';
import { rpc } from '@qapda/auth-ui';
import { formatINR, rupees } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Badge, Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Input, Notice } from '@qapda/ui';

export interface PendingSku { id: string; product_id: string; code: string; colour: string | null; size: string; mrp_paise: number; brand_rate_paise: number; mrp_status: string; mrp_note: string | null }

/** "1,299" or "1299.50" → paise; null if not a valid rupee amount (max 2 decimals). */
function parseRupees(text: string): number | null {
  const t = text.trim().replace(/,/g, '').replace(/^₹\s*/, '');
  if (!/^\d+(\.\d{1,2})?$/.test(t)) return null;
  return rupees(Number(t));
}

function SkuRow({ sku }: { sku: PendingSku }) {
  const [mrp, setMrp] = useState((sku.mrp_paise / 100).toFixed(sku.mrp_paise % 100 ? 2 : 0));
  const [note, setNote] = useState('');
  const [state, setState] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const paise = parseRupees(mrp);
  const check = paise === null ? { ok: false as const, message: 'Enter the MRP in rupees, e.g. 499' } : checkMrpDecision(paise, sku.brand_rate_paise);

  async function decide(decision: 'approved' | 'rejected') {
    if (decision === 'approved' && !check.ok) return setState({ tone: 'danger', text: check.message });
    if (decision === 'rejected' && !note.trim()) return setState({ tone: 'danger', text: 'Write a reason for rejecting; the brand sees it.' });
    setBusy(true); setState(null);
    try {
      await decideMrp(rpc(browserSupabase()), sku.id, decision, decision === 'approved' ? paise : null, note.trim());
      setState({ tone: 'success', text: decision === 'approved' ? `Approved at ${formatINR(paise!)}.` : 'Rejected. The brand sees your note.' });
    } catch (e) {
      setState({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong.' });
      setBusy(false);
    }
  }

  const done = state?.tone === 'success';
  return (
    <li className="flex flex-col gap-3 px-3 py-3">
      <div className="flex flex-wrap items-center justify-between gap-2 text-sm">
        <span className="font-medium">{sku.code} <span className="font-normal text-muted-foreground">· {[sku.colour, sku.size].filter(Boolean).join(' · ')}</span></span>
        <span className="text-muted-foreground">
          Brand proposes {formatINR(sku.mrp_paise)} · brand rate {formatINR(sku.brand_rate_paise)}
          {paise ? ` (${formatBps(brandShareBps(paise, sku.brand_rate_paise))} of MRP)` : ''}
        </span>
      </div>
      {!done && (
        <div className="grid gap-2 sm:grid-cols-[9rem_1fr_auto_auto] sm:items-center">
          <Input aria-label={`MRP for ${sku.code}`} inputMode="decimal" value={mrp} onChange={(e) => setMrp(e.target.value)} />
          <Input aria-label={`Note for ${sku.code}`} placeholder="Note (required to reject)" value={note} onChange={(e) => setNote(e.target.value)} />
          <Button size="sm" disabled={busy} onClick={() => decide('approved')}>
            {paise !== null && paise !== sku.mrp_paise ? 'Approve at this MRP' : 'Approve'}
          </Button>
          <Button size="sm" variant="outline" disabled={busy} onClick={() => decide('rejected')}>Reject</Button>
        </div>
      )}
      {!done && !check.ok && paise !== null && <Notice tone="warning">{check.message}</Notice>}
      {state && <Notice tone={state.tone}>{state.text}</Notice>}
    </li>
  );
}

export function MrpProduct({ brand, name, code, category, refs, skus }: { brand: string; name: string; code: string; category: string | null; refs: CompetitorRef[]; skus: PendingSku[] }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex flex-wrap items-center gap-2">{name} <Badge>{brand}</Badge>{category && <Badge tone="info">{category}</Badge>}</CardTitle>
        <CardDescription>{code} · {skus.length} SKU{skus.length === 1 ? '' : 's'} waiting</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <div className="text-sm">
          <p className="font-medium">Competitor references</p>
          {refs.length === 0 ? <p className="text-muted-foreground">None given by the brand.</p> : (
            <ul className="mt-1 list-disc pl-5">
              {refs.map((r, i) => (
                <li key={i}>
                  {r.brand}{r.product ? ` — ${r.product}` : ''}{typeof r.mrp_paise === 'number' ? `: ${formatINR(r.mrp_paise)}` : ''}
                  {r.url && /^https?:\/\//.test(r.url) ? <> · <a className="underline" href={r.url} target="_blank" rel="noreferrer noopener">link</a></> : null}
                </li>
              ))}
            </ul>
          )}
        </div>
        <ul className="divide-y divide-border rounded-md border border-border">{skus.map((s) => <SkuRow key={s.id} sku={s} />)}</ul>
      </CardContent>
    </Card>
  );
}
