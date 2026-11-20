import { describe, it, expect } from 'vitest';
import { PDFDocument } from 'pdf-lib';
import {
  issueBlock, A4_24, ROLL_50x25, placement, pageCount, checkPrintRun, stickerLines, printedSerial, printedMrp,
  stickerSheetPdf, boxLabelPdf, normaliseSerial,
  ScanQueue, memoryStore, orderForApply, type QueuedScan, type SyncResponse,
  receiveBox, spotCheck, boxesNotReceived, type BoxState, type BoxPiece,
  packReturnBox, inspectReturnBox, type ReturnCandidate, pieceUrl, boxUrl,
} from './src';

const F1 = 'franchisee-1';
const F2 = 'franchisee-2';
const BRAND = 'brand-colin';
const [S1, S2, S3, S4, BOX] = issueBlock(5);

describe('stickers', () => {
  it('print MRP with Indian grouping, the SKU, and the serial in two typeable groups', () => {
    const lines = stickerLines({ serial: S1!, mrpPaise: 12999900, skuCode: 'CLN-TRK-WHT-M', colour: 'White', size: 'M' });
    expect(lines).toEqual(['MRP Rs. 1,29,999', '(Incl. of all taxes)', 'CLN-TRK-WHT-M', 'White · Size M', printedSerial(S1!)]);
    expect(printedMrp(29950)).toBe('MRP Rs. 299.50');
    expect(normaliseSerial(printedSerial(S1!))).toBe(S1); // typed back exactly as printed
  });

  it('lay out 24 per A4 sheet, left to right then down', () => {
    expect(placement(0, A4_24)).toEqual({ page: 0, xMm: 6.5, yMm: 13.1 });
    expect(placement(2, A4_24)).toMatchObject({ page: 0, xMm: 6.5 + 2 * 66 });
    expect(placement(3, A4_24)).toMatchObject({ page: 0, xMm: 6.5, yMm: 13.1 + 33.9 });
    expect(placement(24, A4_24)).toMatchObject({ page: 1, xMm: 6.5, yMm: 13.1 });
    expect(pageCount(25, A4_24)).toBe(2);
    expect(pageCount(3, ROLL_50x25)).toBe(3);
  });

  it('refuse a bad print run before anything is printed', () => {
    const problems = checkPrintRun([
      { serial: S1!, mrpPaise: 20000, skuCode: 'A' },
      { serial: S1!, mrpPaise: 20000, skuCode: 'A' },
      { serial: 'NOTASERIAL', mrpPaise: 20000, skuCode: 'A' },
      { serial: S2!, mrpPaise: 199.5, skuCode: 'A' },
      { serial: S3!, mrpPaise: 0, skuCode: ' ' },
    ]);
    expect(problems).toEqual([
      `${S1}: printed twice in this run`,
      'NOTASERIAL: not a valid QAPDA serial',
      `${S2}: MRP must be whole paise`,
      `${S3}: MRP must be more than zero`,
      `${S3}: SKU code missing`,
    ]);
    expect(checkPrintRun([])).toEqual(['Nothing to print']);
  });

  it('produce a PDF with the right number of pages', async () => {
    const items = issueBlock(30).map((serial) => ({ serial, mrpPaise: 49900, skuCode: 'CLN-TRK-BLK-L', size: 'L' }));
    const a4 = await PDFDocument.load(await stickerSheetPdf(items, A4_24));
    expect(a4.getPageCount()).toBe(2);
    const byDefault = await PDFDocument.load(await stickerSheetPdf(items.slice(0, 2)));
    expect(byDefault.getPage(0).getSize().width).toBeCloseTo((50 * 72) / 25.4); // default: 50 × 25 mm roll
    const roll = await PDFDocument.load(await stickerSheetPdf(items.slice(0, 3), ROLL_50x25));
    expect(roll.getPageCount()).toBe(3);
    await expect(stickerSheetPdf([{ serial: 'BAD', mrpPaise: 1, skuCode: 'X' }])).rejects.toThrow('Cannot print');
  });

  it('produce one box label per box, listing the piece serials, and refuse a bad box', async () => {
    const box = { serial: BOX!, boxNo: 2, boxCount: 5, orderRef: 'PO-1042', fromName: 'Colin', toName: 'Sharma Garments', pieceSerials: issueBlock(24) };
    const pdf = await PDFDocument.load(await boxLabelPdf([box, { ...box, boxNo: 3 }]));
    expect(pdf.getPageCount()).toBe(2);
    const big = await PDFDocument.load(await boxLabelPdf([{ ...box, pieceSerials: issueBlock(300) }]));
    expect(big.getPageCount()).toBeGreaterThan(1); // long piece list continues on extra pages
    await expect(boxLabelPdf([{ ...box, boxNo: 6 }])).rejects.toThrow('not a valid box number');
    await expect(boxLabelPdf([{ ...box, pieceSerials: [] }])).rejects.toThrow('has no pieces');
    await expect(boxLabelPdf([{ ...box, pieceSerials: [S1!, S1!] }])).rejects.toThrow('listed twice');
    await expect(boxLabelPdf([{ ...box, pieceSerials: ['BADSERIAL1'] }])).rejects.toThrow('not valid piece serials');
  });
});

describe('offline scan queue', () => {
  let n = 0;
  const queue = (store = memoryStore()) =>
    new ScanQueue(store, { deviceId: 'phone-1', orgId: F1, newId: () => `id-${++n}` });

  it('keeps scans on the phone, refuses unreadable codes and an immediate double scan', async () => {
    const q = queue();
    expect((await q.add('https://example.com/x', 'pos_sale', '2026-11-20T10:00:00Z')).ok).toBe(false);
    expect((await q.add(pieceUrl(S1!), 'pos_sale', '2026-11-20T10:00:00Z')).ok).toBe(true);
    const again = await q.add(pieceUrl(S1!), 'pos_sale', '2026-11-20T10:00:01Z');
    expect(again).toMatchObject({ ok: false, reason: 'duplicate' });
    const box = await q.add(boxUrl(BOX!), 'receive', '2026-11-20T10:01:00Z');
    expect(box.ok && box.scan.boxSerial).toBe(BOX);
    expect(await q.pending()).toHaveLength(2);
  });

  it('sends when back online; a failed send leaves everything pending for the next try', async () => {
    const q = queue();
    await q.add(S1!, 'pos_sale', '2026-11-20T10:00:00Z');
    await q.add(S2!, 'pos_sale', '2026-11-20T10:00:05Z');
    expect(await q.sync(async () => { throw new Error('offline'); }, '2026-11-20T11:00:00Z')).toEqual({ sent: 0, failed: true });
    expect(await q.pending()).toHaveLength(2);
    const accept = async (b: QueuedScan[]): Promise<SyncResponse> =>
      b.map((s) => ({ clientScanId: s.clientScanId, result: s.pieceSerial === S2 ? 'rejected' : 'accepted', ...(s.pieceSerial === S2 ? { reason: 'Piece already sold' } : {}) }));
    expect(await q.sync(accept, '2026-11-20T11:00:00Z')).toEqual({ sent: 2, failed: false });
    expect(await q.pending()).toHaveLength(0);
    expect(await q.rejected()).toMatchObject([{ pieceSerial: S2, reason: 'Piece already sold' }]);
  });

  it('sends in batches, oldest first', async () => {
    const q = queue();
    const serials = issueBlock(5);
    for (const [i, s] of serials.entries()) await q.add(s, 'audit', `2026-11-20T10:0${4 - i}:00Z`);
    const batches: string[][] = [];
    await q.sync(async (b) => { batches.push(b.map((s) => s.pieceSerial!)); return b.map((s) => ({ clientScanId: s.clientScanId, result: 'accepted' })); }, '2026-11-20T11:00:00Z', 2);
    expect(batches.map((b) => b.length)).toEqual([2, 2, 1]);
    expect(batches.flat()).toEqual([...serials].reverse());
  });

  it('survives an app restart (queue lives in the store, not in memory)', async () => {
    const store = memoryStore();
    await queue(store).add(S1!, 'receive', '2026-11-20T10:00:00Z');
    expect(await queue(store).pending()).toHaveLength(1);
  });

  it('server stores a re-sent scan once and applies scans in the order they happened', () => {
    const base = { deviceId: 'phone-1', orgId: F1, action: 'pos_sale' as const, state: 'pending' as const };
    const a = { ...base, clientScanId: 'a', pieceSerial: S1!, scannedAt: '2026-11-20T10:05:00+05:30' };
    const b = { ...base, clientScanId: 'b', pieceSerial: S2!, scannedAt: '2026-11-20T04:00:00Z' };
    expect(orderForApply([a, b, a]).map((s) => s.clientScanId)).toEqual(['b', 'a']);
  });
});

describe('receive by box', () => {
  const box: BoxState = { serial: BOX!, kind: 'dispatch', status: 'dispatched', addressedTo: F1 };
  const pieces: BoxPiece[] = [S1!, S2!, S3!].map((serial) => ({ serial, skuCode: 'CLN-TRK-WHT-M', status: 'dispatched' }));
  const now = '2026-11-20T10:00:00Z';

  it('one scan receives every piece in the box and starts their clocks', () => {
    expect(receiveBox(box, pieces, F1, now)).toEqual({ ok: true, receivedAt: now, received: [S1, S2, S3], missing: [], skipped: [], alert: [] });
  });

  it('pieces reported missing are not received', () => {
    const r = receiveBox(box, pieces, F1, now, [S2!]);
    expect(r).toMatchObject({ ok: true, received: [S1, S3], missing: [S2], alert: ['admin', 'brand'] });
    expect(receiveBox(box, pieces, F1, now, [S4!])).toMatchObject({ ok: false });
  });

  it('refuses a box meant for someone else, not yet dispatched, already received, or a return box', () => {
    expect(receiveBox(box, pieces, F2, now)).toEqual({ ok: false, reason: 'Box is addressed to another retailer', alert: ['brand', 'admin'] });
    expect(receiveBox({ ...box, status: 'sealed' }, pieces, F1, now)).toMatchObject({ ok: false });
    expect(receiveBox({ ...box, status: 'received' }, pieces, F1, now)).toEqual({ ok: false, reason: 'Box already received' });
    expect(receiveBox({ ...box, kind: 'return' }, pieces, F1, now)).toMatchObject({ ok: false });
  });

  it('a voided piece still listed in the box is set aside, not received', () => {
    const r = receiveBox(box, [...pieces, { serial: S4!, skuCode: 'X', status: 'void' }], F1, now);
    expect(r).toMatchObject({ ok: true, skipped: [{ serial: S4, status: 'void' }] });
  });

  it('a box missing from a multi-box order is listed for admin and the brand', () => {
    const order: BoxState[] = [
      { ...box, serial: 'B1', status: 'received' }, { ...box, serial: 'B2', status: 'opened' }, { ...box, serial: 'B3' },
    ];
    expect(boxesNotReceived(order)).toEqual(['B3']);
  });

  it('spot check flags a piece from another box', () => {
    expect(spotCheck(pieces, [S1!, S4!, S1!])).toEqual({ ok: false, matched: [S1], notInThisBox: [S4], duplicates: [S1] });
  });
});

describe('return boxing', () => {
  const piece = (serial: string, over: Partial<ReturnCandidate> = {}): ReturnCandidate => ({
    serial, holderOrgId: F1, receivedAt: '2026-11-01T10:00:00Z', status: 'received', brandOrgId: BRAND, skuCode: 'CLN-TRK-WHT-M', ...over,
  });
  const stock = new Map([
    [S1!, piece(S1!)],
    [S2!, piece(S2!, { brandOrgId: 'brand-loria' })],
    [S3!, piece(S3!, { receivedAt: '2026-10-01T10:00:00Z' })],
    [S4!, piece(S4!, { holderOrgId: F2 })],
  ]);
  const lookup = (s: string) => stock.get(s);

  it('accepts good pieces and counts them per brand', () => {
    const r = packReturnBox(F1, '2026-11-20T10:00:00Z', [{ serial: S1!, qrIntact: true }, { serial: S2!, qrIntact: true }], lookup);
    expect(r).toMatchObject({ ok: true, perBrand: { [BRAND]: 1, 'brand-loria': 1 } });
  });

  it('cannot seal while it holds a refused piece: damaged QR, past 30 days, someone else\'s, unknown, or scanned twice', () => {
    const r = packReturnBox(F1, '2026-11-20T10:00:00Z', [
      { serial: S1!, qrIntact: false }, { serial: S3!, qrIntact: true }, { serial: S4!, qrIntact: true },
      { serial: S2!, qrIntact: true }, { serial: S2!, qrIntact: true }, { serial: BOX!, qrIntact: true },
    ], lookup);
    expect(r.ok).toBe(false);
    expect(r.rejected).toEqual([
      { serial: S1, reason: 'QR missing or damaged: not accepted for return' },
      { serial: S3, reason: 'Past the 30-day return window' },
      { serial: S4, reason: 'Piece belongs to another retailer' },
      { serial: BOX, reason: 'Unknown piece' },
    ]);
    expect(r.duplicates).toEqual([S2]);
    expect(r.flagToAdmin).toEqual([S4]); // another retailer's piece is flagged to admin
  });

  it('an empty box cannot be sealed', () => {
    expect(packReturnBox(F1, '2026-11-20T10:00:00Z', [], lookup).ok).toBe(false);
  });

  it('inspection at the other end finds missing, extra and damaged pieces', () => {
    expect(inspectReturnBox([S1!, S2!], [{ serial: S1!, qrIntact: true }, { serial: S2!, qrIntact: true }]).ok).toBe(true);
    expect(inspectReturnBox([S1!, S2!], [{ serial: S1!, qrIntact: false }, { serial: S3!, qrIntact: true }])).toEqual({
      ok: false, received: [S1], missing: [S2], extra: [S3], damagedQr: [S1],
    });
  });
});
