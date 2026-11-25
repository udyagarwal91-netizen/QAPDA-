/**
 * Bulk listing by CSV (PRD 15.5; decision 0008: CSV now, Excel later). One row per child SKU with the product
 * columns repeated. Rows are checked one by one; good rows are saved, bad rows are listed with the reason.
 */
import { checkMrpDecision } from './mrp';
import { baseCode, colourCodeFor, skuCode, DEFAULT_COLOURS, type Colour } from './listing';

export const BULK_COLUMNS = [
  'product_name', 'base_code', 'category', 'collection', 'sub_brand', 'tags', 'hsn', 'gst_percent', 'description',
  'colour', 'colour_code', 'size', 'sku_code', 'mrp', 'brand_rate', 'stock',
] as const;
export const BULK_CHUNK_ROWS = 500;

export const BULK_TEMPLATE = [
  BULK_COLUMNS.join(','),
  'Colin Classic Trunk,CLN-TRK,Innerwear,Core basics,Colin,Mens|Cotton,6107,5,Soft cotton trunk,White,WHT,M,,349,150,120',
  'Colin Classic Trunk,CLN-TRK,Innerwear,Core basics,Colin,Mens|Cotton,6107,5,Soft cotton trunk,White,WHT,L,,349,150,120',
  'Colin Classic Trunk,CLN-TRK,Innerwear,Core basics,Colin,Mens|Cotton,6107,5,Soft cotton trunk,Black,BLK,M,,349,150,80',
].join('\r\n') + '\r\n';

/** RFC 4180 CSV: quoted fields, doubled quotes, commas and line breaks inside quotes; CRLF or LF. */
export function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let quoted = false;
  const t = text.replace(/^﻿/, '');
  for (let i = 0; i < t.length; i++) {
    const ch = t[i]!;
    if (quoted) {
      if (ch === '"') { if (t[i + 1] === '"') { field += '"'; i++; } else quoted = false; }
      else field += ch;
    } else if (ch === '"' && field === '') quoted = true;
    else if (ch === ',') { row.push(field); field = ''; }
    else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && t[i + 1] === '\n') i++;
      row.push(field); field = '';
      if (row.some((f) => f.trim() !== '')) rows.push(row);
      row = [];
    } else field += ch;
  }
  row.push(field);
  if (row.some((f) => f.trim() !== '')) rows.push(row);
  return rows;
}

/** "1,299.50" → 129950 paise; null if not a rupee amount. No floating point. */
export function rupeesTextToPaise(text: string): number | null {
  const t = text.trim().replace(/,/g, '').replace(/^₹\s*/, '');
  const m = t.match(/^(\d{1,9})(?:\.(\d{1,2}))?$/);
  if (!m) return null;
  return Number(m[1]) * 100 + Number((m[2] ?? '').padEnd(2, '0'));
}

export interface BulkRowError { row: number; message: string }
export interface BulkProduct {
  key: string; rows: number[];
  product: {
    name: string; base_code: string; category: string; collection: string; sub_brand: string; tags: string[]; hsn: string;
    gst_bps: number; description: string; has_colours: boolean; sizes: string[]; colours: Colour[];
    skus: Array<{ code: string; colour: string | null; size: string; mrp_paise: number; brand_rate_paise: number; stock: number }>;
  };
}

/**
 * Turns CSV text into products ready to save, plus per-row errors. Row numbers are as in the spreadsheet
 * (header = row 1). `categories` is QAPDA's category list.
 */
export function readBulkCsv(text: string, categories: string[]): { products: BulkProduct[]; errors: BulkRowError[]; rows: number } {
  const all = parseCsv(text);
  const errors: BulkRowError[] = [];
  if (!all.length) return { products: [], errors: [{ row: 1, message: 'The file is empty' }], rows: 0 };
  const header = all[0]!.map((h) => h.trim().toLowerCase());
  const missing = BULK_COLUMNS.filter((c) => !['base_code', 'collection', 'sub_brand', 'tags', 'description', 'colour', 'colour_code', 'sku_code'].includes(c) && !header.includes(c));
  if (missing.length) return { products: [], errors: [{ row: 1, message: `Missing columns: ${missing.join(', ')}. Download the template.` }], rows: all.length - 1 };
  const col = (r: string[], name: string) => (r[header.indexOf(name)] ?? '').trim();
  const byKey = new Map<string, BulkProduct>();
  const catByLower = new Map(categories.map((c) => [c.toLowerCase(), c]));

  all.slice(1).forEach((r, i) => {
    const rowNo = i + 2;
    const fail = (m: string) => errors.push({ row: rowNo, message: m });
    const name = col(r, 'product_name');
    if (!name) return fail('product_name is empty');
    const base = (col(r, 'base_code') || baseCode(name, 'initials')).toUpperCase();
    const category = catByLower.get(col(r, 'category').toLowerCase());
    if (!category) return fail(`Unknown category "${col(r, 'category')}". Use one of: ${categories.join(', ')}`);
    const size = col(r, 'size').toUpperCase();
    if (!size) return fail('size is empty');
    const mrp = rupeesTextToPaise(col(r, 'mrp'));
    const rate = rupeesTextToPaise(col(r, 'brand_rate'));
    if (mrp === null || mrp <= 0) return fail(`mrp "${col(r, 'mrp')}" is not a rupee amount`);
    if (rate === null || rate <= 0) return fail(`brand_rate "${col(r, 'brand_rate')}" is not a rupee amount`);
    const capCheck = checkMrpDecision(mrp, rate);
    if (!capCheck.ok) return fail('brand_rate cannot be more than 50% of mrp');
    const stockText = col(r, 'stock') || '0';
    if (!/^\d+$/.test(stockText)) return fail(`stock "${stockText}" must be a whole number`);
    const gstText = col(r, 'gst_percent');
    const gstM = gstText.match(/^(\d{1,2})(?:\.(\d{1,2}))?$/);
    const gst = gstM ? Number(gstM[1]) * 100 + Number((gstM[2] ?? '').padEnd(2, '0')) : NaN;
    if (!(gst > 0 && gst <= 2800)) return fail(`gst_percent "${gstText}" must be between 0.01 and 28`);
    const hsn = col(r, 'hsn');
    if (!/^\d{4,8}$/.test(hsn)) return fail(`hsn "${hsn}" must be 4 to 8 digits`);

    const key = `${base}`;
    let p = byKey.get(key);
    if (!p) {
      p = { key, rows: [], product: {
        name, base_code: base, category, collection: col(r, 'collection'), sub_brand: col(r, 'sub_brand'),
        tags: col(r, 'tags').split('|').map((t) => t.trim()).filter(Boolean), hsn, gst_bps: gst, description: col(r, 'description'),
        has_colours: false, sizes: [], colours: [], skus: [] } };
      byKey.set(key, p);
    } else if (p.product.name !== name) {
      return fail(`base_code ${base} is already used by "${p.product.name}" in this file`);
    }
    const colourName = col(r, 'colour');
    let colourCode: string | null = null;
    if (colourName) {
      p.product.has_colours = true;
      let c = p.product.colours.find((x) => x.name.toLowerCase() === colourName.toLowerCase());
      if (!c) {
        const known = DEFAULT_COLOURS.find((x) => x.name.toLowerCase() === colourName.toLowerCase());
        const code = (col(r, 'colour_code') || known?.code || colourCodeFor(colourName, p.product.colours.map((x) => x.code))).toUpperCase();
        c = { name: known?.name ?? colourName, hex: known?.hex ?? '#c9ccc7', code };
        p.product.colours.push(c);
      }
      colourCode = c.code;
    } else if (p.product.skus.some((k) => k.colour)) return fail('colour is empty but other rows of this product have colours');
    const code = (col(r, 'sku_code') || skuCode(base, colourCode, size)).toUpperCase();
    if (p.product.skus.some((k) => k.code === code)) return fail(`SKU code ${code} appears twice`);
    if (!p.product.sizes.includes(size)) p.product.sizes.push(size);
    p.product.skus.push({ code, colour: colourName ? p.product.colours.find((x) => x.code === colourCode)!.name : null, size, mrp_paise: mrp, brand_rate_paise: rate, stock: Number(stockText) });
    p.rows.push(rowNo);
  });
  return { products: [...byKey.values()], errors, rows: all.length - 1 };
}
