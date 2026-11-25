import { describe, it, expect } from 'vitest';
import {
  gstinCheckChar, checkGstin, checkPan, gstinMatchesPan, checkIfsc, checkAccountNumber, normaliseIndianMobile,
  needsMfa, invitableRoles, canSeeBrandScreen, MFA_ROLES, bankActiveFrom, mfaIsFresh, friendly,
  myLoginState, inviteMember, AuthActionError, type RpcClient,
} from './src';

describe('KYC formats', () => {
  it('accept real GST numbers and compute their check character', () => {
    for (const g of ['27AAPFU0939F1ZV', '29AAGCB7383J1Z4', '33AAACH7409R1Z8', '24AAACC1206D1ZM']) {
      expect(checkGstin(g)).toEqual({ ok: true, value: g });
      expect(gstinCheckChar(g.slice(0, 14))).toBe(g.charAt(14));
    }
    expect(checkGstin(' 27aapfu0939f1zv ')).toEqual({ ok: true, value: '27AAPFU0939F1ZV' });
  });
  it('refuse a mistyped GST number', () => {
    expect(checkGstin('27AAPFU0939F1ZW')).toMatchObject({ ok: false, message: expect.stringContaining('check digit') });
    expect(checkGstin('27AAPFU0939F1Z')).toMatchObject({ ok: false });
    expect(checkGstin('00AAPFU0939F1ZV')).toMatchObject({ ok: false, message: expect.stringContaining('state') });
  });
  it('check PAN, PAN-in-GST, IFSC and account numbers', () => {
    expect(checkPan('aapfu0939f')).toEqual({ ok: true, value: 'AAPFU0939F' });
    expect(checkPan('AAPXU0939F').ok).toBe(false); // X is not a PAN holder type
    expect(gstinMatchesPan('27AAPFU0939F1ZV', 'AAPFU0939F')).toBe(true);
    expect(gstinMatchesPan('27AAPFU0939F1ZV', 'AAGCB7383J')).toBe(false);
    expect(checkIfsc('hdfc0001234')).toEqual({ ok: true, value: 'HDFC0001234' });
    expect(checkIfsc('HDFC1001234').ok).toBe(false);
    expect(checkAccountNumber('1234 5678 9012')).toEqual({ ok: true, value: '123456789012' });
    expect(checkAccountNumber('12345').ok).toBe(false);
  });
  it('normalise Indian mobile numbers the way Supabase stores them', () => {
    for (const m of ['9876543210', '09876543210', '+91 98765 43210', '919876543210', '98765-43210']) {
      expect(normaliseIndianMobile(m)).toEqual({ ok: true, value: '919876543210' });
    }
    expect(normaliseIndianMobile('5876543210').ok).toBe(false);
    expect(normaliseIndianMobile('98765').ok).toBe(false);
  });
});

describe('roles (PRD 14.2, decision 0005)', () => {
  it('two-factor for owners, accounts, QAPDA staff and franchisee owners only', () => {
    expect([...MFA_ROLES].sort()).toEqual(['accounts', 'brand_owner', 'franchisee_owner', 'qapda_admin', 'qapda_ops']);
    expect(needsMfa(['packing', 'catalog_manager'])).toBe(false);
    expect(needsMfa(['packing', 'accounts'])).toBe(true);
    expect(needsMfa(['cashier', 'delivery_boy'])).toBe(false);
  });
  it('owners invite every role except owner', () => {
    expect(invitableRoles('brand')).toEqual(['catalog_manager', 'packing', 'accounts', 'returns_desk']);
    expect(invitableRoles('franchisee')).toEqual(['cashier', 'delivery_boy']);
  });
  it('each brand role sees only its screens', () => {
    expect(canSeeBrandScreen(['catalog_manager'], 'products')).toBe(true);
    expect(canSeeBrandScreen(['catalog_manager'], 'settlements')).toBe(false);
    expect(canSeeBrandScreen(['catalog_manager'], 'bank')).toBe(false);
    expect(canSeeBrandScreen(['packing'], 'stickers')).toBe(true);
    expect(canSeeBrandScreen(['packing'], 'products')).toBe(false);
    expect(canSeeBrandScreen(['accounts'], 'settlements')).toBe(true);
    expect(canSeeBrandScreen(['accounts'], 'products')).toBe(false);
    expect(canSeeBrandScreen(['returns_desk'], 'returns')).toBe(true);
    expect(canSeeBrandScreen(['returns_desk'], 'orders')).toBe(false);
    expect(canSeeBrandScreen(['brand_owner'], 'bank')).toBe(true);
  });
});

describe('money-change protection (PRD 23)', () => {
  it('a new bank account starts 24 hours after the change', () => {
    expect(bankActiveFrom('2026-11-25T10:00:00.000Z')).toBe('2026-11-26T10:00:00.000Z');
  });
  it('the authenticator check must be within the last 10 minutes', () => {
    const now = Date.parse('2026-11-25T10:00:00Z');
    expect(mfaIsFresh([{ method: 'totp', timestamp: now / 1000 - 300 }], now)).toBe(true);
    expect(mfaIsFresh([{ method: 'totp', timestamp: now / 1000 - 900 }], now)).toBe(false);
    expect(mfaIsFresh([{ method: 'otp', timestamp: now / 1000 }], now)).toBe(false);
    expect(mfaIsFresh(undefined, now)).toBe(false);
  });
});

describe('client calls', () => {
  const fake = (result: { data: unknown; error: { message: string } | null }, seen: unknown[] = []): RpcClient => ({
    schema: (s) => ({ rpc: async (fn, args) => { seen.push([s, fn, args]); return result; } }),
  });
  it('call the identity functions with the right names and arguments', async () => {
    const seen: unknown[] = [];
    await inviteMember(fake({ data: 'id', error: null }, seen), 'org', '919876543210', 'packing');
    expect(seen).toEqual([['identity', 'invite_member', { target: 'org', phone_e164: '919876543210', member_role: 'packing' }]]);
    expect(await myLoginState(fake({ data: { needs_mfa: true }, error: null }))).toEqual({ needs_mfa: true });
  });
  it('turn database refusals into plain messages', async () => {
    await expect(inviteMember(fake({ data: null, error: { message: 'P0001: Only the owner can invite team members' } }), 'o', 'p', 'packing'))
      .rejects.toThrow(new AuthActionError('Only the owner can invite team members'));
    expect(friendly('')).toMatch(/try again/);
  });
});
