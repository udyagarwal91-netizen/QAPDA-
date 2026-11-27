import { describe, expect, it } from 'vitest';
import { offlineRef, packFresh, ringUpOffline, type OfflinePack } from './src/index';

const pack: OfflinePack = { made_at: '2026-11-27T10:00:00Z', shop: 's',
  pieces: [{ serial: 'ABCDE12345', label: 'Polo · White · M', code: 'POLO-W-M', hsn: '6105', gst_bps: 500, price_paise: 59900 }],
  own: [{ code: 'BELT1', label: 'Leather belt', hsn: '4203', gst_bps: 1200, price_paise: 49900, stock: 2 }] };

describe('offline POS', () => {
  it('rings up a piece from the pack, once', () => {
    const r = ringUpOffline(pack, 'abcde-12345');
    expect(r.ok && r.price_paise).toBe(59900);
    expect(ringUpOffline(pack, 'ABCDE12345', ['ABCDE12345']).ok).toBe(false);
  });
  it('counts own stock against queued bills', () => {
    expect(ringUpOffline(pack, 'belt1', ['BELT1']).ok).toBe(true);
    expect(ringUpOffline(pack, 'BELT1', ['BELT1', 'BELT1']).ok).toBe(false);
  });
  it('refuses codes not in the pack', () => expect(ringUpOffline(pack, 'ZZZ').ok).toBe(false));
  it('trusts a pack for 48 hours', () => {
    expect(packFresh(pack, Date.parse('2026-11-28T10:00:00Z'))).toBe(true);
    expect(packFresh(pack, Date.parse('2026-11-29T10:00:01Z'))).toBe(false);
    expect(packFresh(null)).toBe(false);
  });
  it('makes a safe reference', () => {
    expect(offlineRef(new Date('2026-11-27T10:11:12Z'), () => 0)).toBe('OFF-20261127101112-222222');
    expect(offlineRef()).toMatch(/^OFF-\d{14}-[2-9A-Z]{6}$/);
  });
});
