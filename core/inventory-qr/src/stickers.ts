/**
 * Piece stickers and box labels (PRD 16.1, 16.2; inventory-qr SPEC "B2B core slice").
 * A piece sticker carries the QR (piece link), the MRP, the SKU and the serial printed in two
 * groups of five so it can be typed in by hand if the QR is damaged. A box label carries the box
 * QR, "Box n of N", the order reference, brand, retailer and the list of piece serials inside
 * (PRD 16.2); a long list continues on extra pages for the same box.
 * Default sticker: 50 × 25 mm thermal label (docs/OPEN-QUESTIONS.md #1, until Param fixes the standard).
 *
 * QR codes are drawn as vector squares, so they stay sharp on any printer.
 * The standard PDF fonts have no ₹ sign, so the MRP is printed as "Rs.".
 */
import type { PDFFont, PDFPage } from 'pdf-lib';
// The PDF and QR libraries load only when a PDF is made, so apps that never print (the shop app) do not load them.
type Libs = { pdf: typeof import('pdf-lib'); qr: typeof import('qrcode') };
let libs: Libs | null = null;
async function loadLibs(): Promise<Libs> {
  if (!libs) {
    const [pdf, qr] = await Promise.all([import('pdf-lib'), import('qrcode')]);
    libs = { pdf, qr: ((qr as unknown as { default?: Libs['qr'] }).default ?? qr) as Libs['qr'] };
  }
  return libs;
}
import { assertPaise, formatINR } from '../../ledger/src/index';
import { boxUrl, isValidSerial, pieceUrl } from './serial';

const PT_PER_MM = 72 / 25.4;
const mm = (v: number) => v * PT_PER_MM;

export interface SheetLayout {
  name: string;
  pageWidthMm: number;
  pageHeightMm: number;
  cols: number;
  rows: number;
  labelWidthMm: number;
  labelHeightMm: number;
  marginTopMm: number;
  marginLeftMm: number;
  /** Distance from the left edge of one label to the next (label width + gap). */
  pitchXMm: number;
  /** Distance from the top edge of one label to the next. */
  pitchYMm: number;
}

/** A4 sheet, 24 labels of 63.5 × 33.9 mm (common office label stock, e.g. L7159 size). */
export const A4_24: SheetLayout = {
  name: 'A4 24-up 63.5×33.9 mm',
  pageWidthMm: 210, pageHeightMm: 297, cols: 3, rows: 8,
  labelWidthMm: 63.5, labelHeightMm: 33.9, marginTopMm: 13.1, marginLeftMm: 6.5,
  pitchXMm: 66.0, pitchYMm: 33.9,
};

/** Thermal roll printer, one 50 × 25 mm sticker per page. */
export const ROLL_50x25: SheetLayout = {
  name: 'Roll 50×25 mm',
  pageWidthMm: 50, pageHeightMm: 25, cols: 1, rows: 1,
  labelWidthMm: 50, labelHeightMm: 25, marginTopMm: 0, marginLeftMm: 0, pitchXMm: 50, pitchYMm: 25,
};

/** Shipping label, 100 × 150 mm (4 × 6 inch), one box per page. */
export const BOX_100x150: SheetLayout = {
  name: 'Box label 100×150 mm',
  pageWidthMm: 100, pageHeightMm: 150, cols: 1, rows: 1,
  labelWidthMm: 100, labelHeightMm: 150, marginTopMm: 0, marginLeftMm: 0, pitchXMm: 100, pitchYMm: 150,
};

export interface StickerItem {
  serial: string;
  mrpPaise: number;
  skuCode: string;
  size?: string;
  colour?: string;
}

export interface BoxLabel {
  serial: string;
  boxNo: number;
  boxCount: number;
  orderRef: string;
  fromName: string;
  toName: string;
  toAddress?: string;
  pieceSerials: string[];
}

/** "ABCDEFGHJK" → "ABCDE FGHJK": easier to read and type; the space is ignored when typed back. */
export function printedSerial(serial: string): string {
  return `${serial.slice(0, 5)} ${serial.slice(5)}`;
}

/** "MRP Rs. 1,29,999" — Indian digit grouping, no ₹ glyph (not in the standard PDF fonts). */
export function printedMrp(mrpPaise: number): string {
  return `MRP Rs. ${formatINR(mrpPaise).replace('₹', '')}`;
}

export function stickerLines(item: StickerItem): string[] {
  const variant = [item.colour, item.size && `Size ${item.size}`].filter(Boolean).join(' · ');
  return [printedMrp(item.mrpPaise), '(Incl. of all taxes)', item.skuCode, variant, printedSerial(item.serial)].filter(
    (l): l is string => !!l,
  );
}

export interface Placement {
  page: number; // 0-based
  xMm: number; // label's left edge from the page's left edge
  yMm: number; // label's top edge from the page's top edge
}

/** Where label number i goes on the sheet. */
export function placement(i: number, layout: SheetLayout): Placement {
  const perPage = layout.cols * layout.rows;
  const k = i % perPage;
  return {
    page: Math.floor(i / perPage),
    xMm: layout.marginLeftMm + (k % layout.cols) * layout.pitchXMm,
    yMm: layout.marginTopMm + Math.floor(k / layout.cols) * layout.pitchYMm,
  };
}

export function pageCount(labels: number, layout: SheetLayout): number {
  return Math.ceil(labels / (layout.cols * layout.rows));
}

/** Checks a print run before anything is drawn. Returns problems in plain words (empty = fine). */
export function checkPrintRun(items: StickerItem[]): string[] {
  const problems: string[] = [];
  const seen = new Set<string>();
  if (!items.length) problems.push('Nothing to print');
  for (const it of items) {
    if (!isValidSerial(it.serial)) problems.push(`${it.serial}: not a valid QAPDA serial`);
    if (seen.has(it.serial)) problems.push(`${it.serial}: printed twice in this run`);
    seen.add(it.serial);
    try {
      assertPaise(it.mrpPaise, 'MRP');
      if (it.mrpPaise <= 0) problems.push(`${it.serial}: MRP must be more than zero`);
    } catch {
      problems.push(`${it.serial}: MRP must be whole paise`);
    }
    if (!it.skuCode.trim()) problems.push(`${it.serial}: SKU code missing`);
  }
  return problems;
}

/** Draws a QR code with its top-left corner at (xPt, yTopPt) in PDF points. */
function drawQr(page: PDFPage, text: string, xPt: number, yTopPt: number, sidePt: number) {
  const qr = libs!.qr.create(text, { errorCorrectionLevel: 'M' });
  const n = qr.modules.size;
  const quiet = 2; // modules of white border inside the drawn square
  const cell = sidePt / (n + quiet * 2);
  for (let r = 0; r < n; r++) {
    let c = 0;
    while (c < n) {
      if (!qr.modules.get(r, c)) { c++; continue; }
      const start = c;
      while (c < n && qr.modules.get(r, c)) c++;
      page.drawRectangle({
        x: xPt + (start + quiet) * cell,
        y: yTopPt - (r + quiet + 1) * cell,
        width: (c - start) * cell,
        height: cell,
        color: libs!.pdf.rgb(0, 0, 0),
      });
    }
  }
}

/** Largest font size ≤ max at which the text fits the width. */
function fit(font: PDFFont, text: string, maxSize: number, widthPt: number): number {
  let size = maxSize;
  while (size > 4 && font.widthOfTextAtSize(text, size) > widthPt) size -= 0.25;
  return size;
}

async function newDoc(title: string) {
  const { PDFDocument, StandardFonts } = (await loadLibs()).pdf;
  const doc = await PDFDocument.create();
  doc.setTitle(title);
  doc.setCreator('QAPDA');
  const regular = await doc.embedFont(StandardFonts.Helvetica);
  const bold = await doc.embedFont(StandardFonts.HelveticaBold);
  const mono = await doc.embedFont(StandardFonts.CourierBold);
  return { doc, regular, bold, mono };
}

/** Piece stickers for a print run, laid out on the chosen sheet. */
export async function stickerSheetPdf(items: StickerItem[], layout: SheetLayout = ROLL_50x25): Promise<Uint8Array> {
  const problems = checkPrintRun(items);
  if (problems.length) throw new Error(`Cannot print: ${problems.join('; ')}`);
  const { doc, regular, bold, mono } = await newDoc('QAPDA piece stickers');
  const pages: PDFPage[] = [];
  for (let p = 0; p < pageCount(items.length, layout); p++) {
    pages.push(doc.addPage([mm(layout.pageWidthMm), mm(layout.pageHeightMm)]));
  }
  items.forEach((item, i) => {
    const at = placement(i, layout);
    const page = pages[at.page]!;
    const pad = mm(1.5);
    const left = mm(at.xMm);
    const top = mm(layout.pageHeightMm - at.yMm);
    const h = mm(layout.labelHeightMm);
    const w = mm(layout.labelWidthMm);
    const qrSide = Math.min(h - 2 * pad, w * 0.45);
    drawQr(page, pieceUrl(item.serial), left + pad, top - pad, qrSide);
    const textX = left + pad + qrSide + mm(1);
    const textW = w - (textX - left) - pad;
    const [mrp, tax, ...rest] = stickerLines(item);
    const serialLine = rest.pop()!;
    let y = top - pad - mm(3.2);
    const mrpSize = fit(bold, mrp!, 9, textW);
    page.drawText(mrp!, { x: textX, y, size: mrpSize, font: bold });
    y -= mm(2.6);
    page.drawText(tax!, { x: textX, y, size: fit(regular, tax!, 5.5, textW), font: regular });
    for (const line of rest) {
      y -= mm(3);
      page.drawText(line, { x: textX, y, size: fit(regular, line, 7, textW), font: regular });
    }
    page.drawText(serialLine, {
      x: textX, y: top - h + pad + mm(0.5), size: fit(mono, serialLine, 9, textW), font: mono,
    });
  });
  return doc.save();
}

export interface ShopLabel { code: string; name: string; pricePaise: number; variant?: string }

/** Price labels for a shop's own products: QR of the product code, name, "Rs. 99", code. One label per piece. */
export async function shopLabelPdf(labels: ShopLabel[], layout: SheetLayout = ROLL_50x25): Promise<Uint8Array> {
  if (!labels.length) throw new Error('Cannot print: nothing to print');
  for (const l of labels) {
    if (!/^[A-Z0-9-]{4,32}$/.test(l.code)) throw new Error(`Cannot print: ${l.code} is not a valid product code`);
    assertPaise(l.pricePaise, 'price');
    if (l.pricePaise <= 0) throw new Error(`Cannot print: ${l.code} has no price`);
  }
  const { doc, regular, bold, mono } = await newDoc('Shop price labels');
  const pages: PDFPage[] = [];
  for (let p = 0; p < pageCount(labels.length, layout); p++) pages.push(doc.addPage([mm(layout.pageWidthMm), mm(layout.pageHeightMm)]));
  labels.forEach((l, i) => {
    const at = placement(i, layout);
    const page = pages[at.page]!;
    const pad = mm(1.5), left = mm(at.xMm), top = mm(layout.pageHeightMm - at.yMm), h = mm(layout.labelHeightMm), w = mm(layout.labelWidthMm);
    const qrSide = Math.min(h - 2 * pad, w * 0.45);
    drawQr(page, l.code, left + pad, top - pad, qrSide);
    const textX = left + pad + qrSide + mm(1), textW = w - (textX - left) - pad;
    const price = `Rs. ${formatINR(l.pricePaise).replace('₹', '')}`;
    let y = top - pad - mm(3.2);
    page.drawText(price, { x: textX, y, size: fit(bold, price, 9, textW), font: bold });
    y -= mm(2.6);
    page.drawText('(Incl. of all taxes)', { x: textX, y, size: fit(regular, '(Incl. of all taxes)', 5.5, textW), font: regular });
    for (const line of [l.name, l.variant].filter((x): x is string => !!x)) {
      y -= mm(3);
      page.drawText(line, { x: textX, y, size: fit(regular, line, 7, textW), font: regular });
    }
    page.drawText(l.code, { x: textX, y: top - h + pad + mm(0.5), size: fit(mono, l.code, 9, textW), font: mono });
  });
  return doc.save();
}

/** One shipping label per box: box QR, "Box n of N", order, from / to, and every piece serial inside. */
export async function boxLabelPdf(labels: BoxLabel[], layout: SheetLayout = BOX_100x150): Promise<Uint8Array> {
  if (!labels.length) throw new Error('Cannot print: no boxes');
  for (const b of labels) {
    if (!isValidSerial(b.serial)) throw new Error(`Cannot print: ${b.serial} is not a valid QAPDA serial`);
    if (!Number.isInteger(b.boxNo) || !Number.isInteger(b.boxCount) || b.boxNo < 1 || b.boxNo > b.boxCount) {
      throw new Error(`Cannot print: box ${b.boxNo} of ${b.boxCount} is not a valid box number`);
    }
    if (!b.pieceSerials.length) throw new Error(`Cannot print: box ${b.boxNo} has no pieces`);
    const bad = b.pieceSerials.filter((s) => !isValidSerial(s));
    if (bad.length) throw new Error(`Cannot print: not valid piece serials: ${bad.join(', ')}`);
    if (new Set(b.pieceSerials).size !== b.pieceSerials.length) throw new Error(`Cannot print: a piece is listed twice in box ${b.boxNo}`);
  }
  const { doc, regular, bold, mono } = await newDoc('QAPDA box labels');
  const W = mm(layout.pageWidthMm);
  const H = mm(layout.pageHeightMm);
  const pad = mm(5);
  const textW = W - 2 * pad;
  const cols = 5;
  const rowH = mm(3.4);
  const listSize = fit(mono, 'XXXXXXXXXX', 7.5, textW / cols - mm(1));

  /** Writes serials in columns from y down to the bottom margin; returns how many fitted. */
  const writeList = (page: PDFPage, serials: string[], yTop: number): number => {
    const rows = Math.max(1, Math.floor((yTop - pad) / rowH));
    const n = Math.min(serials.length, rows * cols);
    for (let i = 0; i < n; i++) {
      const r = Math.floor(i / cols);
      page.drawText(serials[i]!, { x: pad + (i % cols) * (textW / cols), y: yTop - (r + 1) * rowH, size: listSize, font: mono });
    }
    return n;
  };

  for (const b of labels) {
    const page = doc.addPage([W, H]);
    const qrSide = Math.min(W - 2 * pad, H * 0.36);
    drawQr(page, boxUrl(b.serial), (W - qrSide) / 2, H - pad, qrSide);
    let y = H - pad - qrSide - mm(8);
    const big = `BOX ${b.boxNo} OF ${b.boxCount}`;
    page.drawText(big, { x: pad, y, size: fit(bold, big, 26, textW), font: bold });
    y -= mm(7);
    const ser = printedSerial(b.serial);
    page.drawText(ser, { x: pad, y, size: fit(mono, ser, 15, textW), font: mono });
    const lines: Array<[string, PDFFont, number]> = [
      [`Order ${b.orderRef}  ·  ${b.pieceSerials.length} pieces`, bold, 11],
      [`From: ${b.fromName}`, regular, 10],
      [`To: ${b.toName}`, bold, 11],
      ...(b.toAddress ? [[b.toAddress, regular, 9] as [string, PDFFont, number]] : []),
    ];
    for (const [text, font, size] of lines) {
      y -= mm(5.5);
      page.drawText(text, { x: pad, y, size: fit(font, text, size, textW), font });
    }
    y -= mm(5);
    page.drawText('Pieces in this box:', { x: pad, y, size: 8, font: bold });
    let done = writeList(page, b.pieceSerials, y - mm(1));
    let cont = 1;
    while (done < b.pieceSerials.length) {
      const more = doc.addPage([W, H]);
      const head = `Box ${printedSerial(b.serial)} (${b.boxNo} of ${b.boxCount}), order ${b.orderRef} — pieces, continued (${++cont})`;
      more.drawText(head, { x: pad, y: H - pad - mm(4), size: fit(bold, head, 9, textW), font: bold });
      done += writeList(more, b.pieceSerials.slice(done), H - pad - mm(6));
    }
  }
  return doc.save();
}
