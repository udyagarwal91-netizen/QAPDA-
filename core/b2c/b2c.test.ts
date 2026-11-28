import { describe, expect, it } from 'vitest';
import { acceptSecondsLeft, returnPhotoPath } from './src/index';

describe('b2c timer and photos', () => {
  it('counts down 5 minutes from the offer', () => {
    const t = Date.parse('2026-11-27T10:00:00Z');
    expect(acceptSecondsLeft({ offered_at: '2026-11-27T10:00:00Z', created_at: '' }, t)).toBe(300);
    expect(acceptSecondsLeft({ offered_at: null, paid_at: '2026-11-27T09:58:00Z', created_at: '' }, t)).toBe(180);
    expect(acceptSecondsLeft({ paid_at: '2026-11-27T09:50:00Z', created_at: '' }, t)).toBe(0);
  });
  it('builds a safe photo path', () => {
    expect(returnPhotoPath('u1', 'r1', 1, 'IMG 2.JPEG')).toBe('u1/r1/photo-1.jpg');
    expect(returnPhotoPath('u1', 'r1', 2, 'x.png')).toBe('u1/r1/photo-2.png');
  });
});
