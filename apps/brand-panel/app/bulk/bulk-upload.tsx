'use client';
import { useState } from 'react';
import { BULK_CHUNK_ROWS, BULK_COLUMNS, BULK_TEMPLATE, readBulkCsv, type BulkRowError } from '@qapda/catalog';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Notice } from '@qapda/ui';

interface Existing { id: string; base_code: string; sizes: string[]; colours: Array<{ name: string; hex: string; code: string }>; has_colours: boolean }

export function BulkUpload({ orgId, categories }: { orgId: string; categories: string[] }) {
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(0);
  const [total, setTotal] = useState(0);
  const [saved, setSaved] = useState<Array<{ code: string; skus: number; id: string }>>([]);
  const [errors, setErrors] = useState<BulkRowError[]>([]);
  const [summary, setSummary] = useState<string | null>(null);

  function downloadTemplate() {
    const url = URL.createObjectURL(new Blob(['﻿' + BULK_TEMPLATE], { type: 'text/csv;charset=utf-8' }));
    const a = document.createElement('a'); a.href = url; a.download = 'qapda-products-template.csv'; a.click(); URL.revokeObjectURL(url);
  }

  async function run(file: File | undefined) {
    if (!file) return;
    if (!/\.csv$/i.test(file.name)) { setSummary(null); setErrors([{ row: 0, message: 'Choose a .csv file. In Excel: File → Save As → CSV (UTF-8).' }]); return; }
    setBusy(true); setSaved([]); setErrors([]); setSummary(null); setDone(0);
    const read = readBulkCsv(await file.text(), categories);
    const errs = [...read.errors];
    setTotal(read.rows);
    const sb = browserSupabase();
    const { data } = await sb.schema('catalog').from('products').select('id, base_code, sizes, colours, has_colours').eq('org_id', orgId);
    const existing = new Map(((data ?? []) as Existing[]).map((p) => [p.base_code, p]));
    const ok: Array<{ code: string; skus: number; id: string }> = [];
    let processed = read.errors.length;
    // Products are saved one by one, about 500 rows at a time between progress updates.
    let sinceUpdate = 0;
    for (const p of read.products) {
      const old = existing.get(p.product.base_code);
      const colours = [...(old?.colours ?? [])];
      for (const c of p.product.colours) if (!colours.some((x) => x.name === c.name)) colours.push(c);
      const payload = {
        ...p.product, ...(old ? { id: old.id } : {}), org_id: orgId,
        sizes: [...new Set([...(old?.sizes ?? []), ...p.product.sizes])], colours, has_colours: p.product.has_colours || (old?.has_colours ?? false),
      };
      const { data: id, error } = await sb.schema('catalog').rpc('save_product', { prod: payload, mode: 'merge' });
      if (error) for (const r of p.rows) errs.push({ row: r, message: `${p.product.base_code}: ${error.message}` });
      else ok.push({ code: p.product.base_code, skus: p.product.skus.length, id: id as string });
      processed += p.rows.length; sinceUpdate += p.rows.length;
      if (sinceUpdate >= BULK_CHUNK_ROWS || p === read.products.at(-1)) { setDone(processed); sinceUpdate = 0; }
    }
    setDone(read.rows);
    errs.sort((a, b) => a.row - b.row);
    setSaved(ok); setErrors(errs);
    const goodRows = ok.reduce((a, x) => a + x.skus, 0);
    setSummary(`${goodRows} of ${read.rows} rows saved as drafts in ${ok.length} product${ok.length === 1 ? '' : 's'}. ${errs.length ? `${errs.length} row${errs.length === 1 ? '' : 's'} need fixing.` : ''}`);
    setBusy(false);
  }

  function downloadErrors() {
    const csv = 'row,problem\r\n' + errors.map((e) => `${e.row},"${e.message.replace(/"/g, '""')}"`).join('\r\n');
    const url = URL.createObjectURL(new Blob(['﻿' + csv], { type: 'text/csv;charset=utf-8' }));
    const a = document.createElement('a'); a.href = url; a.download = 'qapda-upload-problems.csv'; a.click(); URL.revokeObjectURL(url);
  }

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>1. Download the template</CardTitle>
          <CardDescription>Opens in Excel. Columns: {BULK_COLUMNS.join(', ')}. Leave base_code and sku_code empty to build them from the name.</CardDescription>
        </CardHeader>
        <CardContent><Button variant="outline" onClick={downloadTemplate}>Download template (CSV)</Button></CardContent>
      </Card>
      <Card>
        <CardHeader>
          <CardTitle>2. Upload your file</CardTitle>
          <CardDescription>Save it as CSV (Excel: File → Save As → CSV UTF-8). Good rows are saved as drafts and their MRPs go to QAPDA; rows with problems are listed below.</CardDescription>
        </CardHeader>
        <CardContent className="flex flex-col gap-3">
          <input type="file" accept=".csv,text/csv" disabled={busy} aria-label="CSV file" onChange={(e) => void run(e.target.files?.[0])}
            className="text-sm file:mr-3 file:rounded-md file:border file:border-border file:bg-card file:px-3 file:py-2" />
          {total > 0 && (
            <div>
              <div className="h-2 overflow-hidden rounded-full bg-muted" role="progressbar" aria-valuenow={done} aria-valuemax={total} aria-label="Upload progress">
                <div className="h-full bg-primary transition-all" style={{ width: `${Math.round((done / total) * 100)}%` }} />
              </div>
              <p className="mt-1 text-xs text-muted-foreground">{done} of {total} rows checked</p>
            </div>
          )}
          {summary && <Notice tone={errors.length ? 'warning' : 'success'}>{summary}</Notice>}
        </CardContent>
      </Card>
      {saved.length > 0 && (
        <Card><CardHeader><CardTitle>Saved</CardTitle></CardHeader><CardContent>
          <ul className="space-y-1 text-sm">{saved.map((p) => <li key={p.id}><a className="underline" href={`/products/${p.id}`}>{p.code}</a> · {p.skus} SKUs</li>)}</ul>
          <p className="mt-2 text-xs text-muted-foreground">Add images and selling units in each product, then go live once QAPDA approves the MRPs.</p>
        </CardContent></Card>
      )}
      {errors.length > 0 && (
        <Card><CardHeader><CardTitle>Rows to fix</CardTitle><CardDescription>Fix these rows in your file and upload it again; saved rows are updated, not duplicated.</CardDescription></CardHeader><CardContent className="flex flex-col gap-3">
          <ul className="max-h-80 space-y-1 overflow-auto text-sm">{errors.map((e, i) => <li key={i}><strong>{e.row ? `Row ${e.row}` : 'File'}</strong>: {e.message}</li>)}</ul>
          <div><Button size="sm" variant="outline" onClick={downloadErrors}>Download the list</Button></div>
        </CardContent></Card>
      )}
    </>
  );
}
