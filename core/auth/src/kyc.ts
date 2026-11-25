/**
 * KYC format checks (PRD 3.1, 14.1; decision 0005). Until a verification provider is chosen these are the
 * only automatic checks; QAPDA reviews documents by hand. The database repeats the GST and PAN checks.
 */
const GST_CHARS = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

/** GSTIN check character (15th), the official mod-36 scheme. */
export function gstinCheckChar(first14: string): string {
  let sum = 0;
  for (let i = 0; i < 14; i++) {
    const v = GST_CHARS.indexOf(first14.charAt(i));
    if (v < 0) throw new Error('invalid GSTIN character');
    const p = v * (i % 2 === 0 ? 1 : 2);
    sum += Math.floor(p / 36) + (p % 36);
  }
  return GST_CHARS.charAt((36 - (sum % 36)) % 36);
}

export type Check = { ok: true; value: string } | { ok: false; message: string };

const clean = (s: string) => s.trim().toUpperCase().replace(/\s+/g, '');

/** 2-digit state code, the 10-character PAN, entity number, 'Z', check character. */
export function checkGstin(input: string): Check {
  const g = clean(input);
  if (!/^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$/.test(g)) {
    return { ok: false, message: 'GST number must be 15 characters, like 27AAPFU0939F1ZV' };
  }
  const state = Number(g.slice(0, 2));
  if (state < 1 || state > 38 && state !== 97 && state !== 99) return { ok: false, message: 'GST number has an unknown state code' };
  if (gstinCheckChar(g.slice(0, 14)) !== g.charAt(14)) {
    return { ok: false, message: 'GST number is not valid (check digit does not match) — please re-check it' };
  }
  return { ok: true, value: g };
}

/** PAN: 5 letters, 4 digits, 1 letter; 4th letter is the holder type (P person, C company, F firm…). */
export function checkPan(input: string): Check {
  const p = clean(input);
  if (!/^[A-Z]{3}[ABCFGHJLPT][A-Z][0-9]{4}[A-Z]$/.test(p)) {
    return { ok: false, message: 'PAN must be 10 characters, like AAPFU0939F' };
  }
  return { ok: true, value: p };
}

/** The PAN inside a GSTIN (characters 3–12) must match the PAN given. */
export function gstinMatchesPan(gstin: string, pan: string): boolean {
  return clean(gstin).slice(2, 12) === clean(pan);
}

/** IFSC: 4 letters (bank), 0, 6 letters/digits (branch). */
export function checkIfsc(input: string): Check {
  const i = clean(input);
  if (!/^[A-Z]{4}0[A-Z0-9]{6}$/.test(i)) return { ok: false, message: 'IFSC must be 11 characters, like HDFC0001234' };
  return { ok: true, value: i };
}

/** Bank account number: 9–18 digits. */
export function checkAccountNumber(input: string): Check {
  const a = input.replace(/[\s-]/g, '');
  if (!/^[0-9]{9,18}$/.test(a)) return { ok: false, message: 'Account number must be 9 to 18 digits' };
  return { ok: true, value: a };
}

/** Indian mobile number → E.164 without "+" as Supabase stores it (e.g. 919876543210). */
export function normaliseIndianMobile(input: string): Check {
  let d = input.replace(/[\s\-()+]/g, '');
  if (/^0[6-9][0-9]{9}$/.test(d)) d = d.slice(1);
  if (/^[6-9][0-9]{9}$/.test(d)) d = '91' + d;
  if (!/^91[6-9][0-9]{9}$/.test(d)) return { ok: false, message: 'Enter a 10-digit Indian mobile number' };
  return { ok: true, value: d };
}
