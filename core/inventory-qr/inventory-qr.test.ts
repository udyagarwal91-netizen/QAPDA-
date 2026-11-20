import { describe, it, expect } from 'vitest';
import {
  ALPHABET, newSerial, normaliseSerial, isValidSerial, issueBlock, pieceUrl, boxUrl, parseScan,
  canReturnToBrand, dailyClock, checkBox, PieceState,
} from './src';

describe('serials', () => {
  it('are 10 characters from the safe alphabet and self-checking', () => {
    for (let i = 0; i < 500; i++) {
      const s = newSerial();
      expect(s).toHaveLength(10);
      expect([...s].every((c) => ALPHABET.includes(c))).toBe(true);
      expect(isValidSerial(s)).toBe(true);
    }
  });

  it('catch every single-character typo', () => {
    const s = newSerial();
    for (let pos = 0; pos < s.length; pos++) {
      for (const c of ALPHABET) {
        if (c === s.charAt(pos)) continue;
        const typo = s.slice(0, pos) + c + s.slice(pos + 1);
        expect(isValidSerial(typo)).toBe(false);
      }
    }
  });

  it('catch nearly all adjacent swaps', () => {
    let caught = 0, total = 0;
    for (let n = 0; n < 300; n++) {
      const s = newSerial();
      for (let i = 0; i < s.length - 1; i++) {
        if (s.charAt(i) === s.charAt(i + 1)) continue;
        total++;
        const sw = s.slice(0, i) + s.charAt(i + 1) + s.charAt(i) + s.slice(i + 2);
        if (!isValidSerial(sw)) caught++;
      }
    }
    expect(caught / total).toBeGreaterThan(0.95);
  });

  it('accept lower case, spaces and dashes when typed by hand', () => {
    const s = newSerial();
    expect(normaliseSerial(` ${s.slice(0, 5).toLowerCase()}-${s.slice(5)} `)).toBe(s);
  });

  it('reject look-alike characters that are not in the alphabet', () => {
    expect(normaliseSerial('O000000000')).toBeNull();
    expect(normaliseSerial('I111111111')).toBeNull();
  });

  it('issue unique blocks', () => {
    const block = issueBlock(20000);
    expect(new Set(block).size).toBe(20000);
  });

  it('build and read QR links', () => {
    const s = newSerial();
    expect(parseScan(pieceUrl(s))).toEqual({ type: 'piece', serial: s });
    expect(parseScan(boxUrl(s))).toEqual({ type: 'box', serial: s });
    expect(parseScan(s)).toEqual({ type: 'piece', serial: s });
    expect(parseScan('https://evil.example/p/' + s)).toBeNull();
  });
});

describe('30-day return window', () => {
  const piece: PieceState = { serial: newSerial(), holderOrgId: 'F1', receivedAt: '2026-11-01T10:00:00Z', status: 'received' };

  it('allows a return on day 29 with the QR intact', () => {
    expect(canReturnToBrand(piece, 'F1', '2026-11-30T09:00:00Z', true)).toEqual({ ok: true });
  });
  it('refuses on day 30', () => {
    expect(canReturnToBrand(piece, 'F1', '2026-12-01T10:00:00Z', true).ok).toBe(false);
  });
  it('refuses a damaged or missing QR', () => {
    expect(canReturnToBrand(piece, 'F1', '2026-11-05T10:00:00Z', false)).toEqual({
      ok: false, reason: 'QR missing or damaged: not accepted for return',
    });
  });
  it("refuses another retailer's piece", () => {
    expect(canReturnToBrand(piece, 'F2', '2026-11-05T10:00:00Z', true).ok).toBe(false);
  });
  it('alerts on day 25 and closes on day 30', () => {
    expect(dailyClock(piece, '2026-11-26T11:00:00Z')).toBe('alert');
    expect(dailyClock(piece, '2026-11-20T11:00:00Z')).toBe('none');
    expect(dailyClock(piece, '2026-12-01T11:00:00Z')).toBe('close');
  });
});

describe('box packing check', () => {
  const required = { 'CLN-TRK-WHT-M': 2, 'CLN-TRK-BLK-M': 1 };
  it('passes an exact box', () => {
    const r = checkBox(required, [
      { serial: 'A', sku: 'CLN-TRK-WHT-M' }, { serial: 'B', sku: 'CLN-TRK-WHT-M' }, { serial: 'C', sku: 'CLN-TRK-BLK-M' },
    ]);
    expect(r.ok).toBe(true);
  });
  it('blocks short, over, wrong and duplicate scans', () => {
    const r = checkBox(required, [
      { serial: 'A', sku: 'CLN-TRK-WHT-M' }, { serial: 'A', sku: 'CLN-TRK-WHT-M' },
      { serial: 'C', sku: 'CLN-TRK-BLK-M' }, { serial: 'D', sku: 'CLN-TRK-BLK-M' }, { serial: 'E', sku: 'LOR-BRA-RED-34' },
    ]);
    expect(r.ok).toBe(false);
    expect(r.short).toEqual({ 'CLN-TRK-WHT-M': 1 });
    expect(r.over).toEqual({ 'CLN-TRK-BLK-M': 1 });
    expect(r.wrongSku).toEqual(['E']);
    expect(r.duplicates).toEqual(['A']);
  });
});
