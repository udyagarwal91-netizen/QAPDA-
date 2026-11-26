/**
 * Piece and box serials (Architecture Section 6).
 * 10 characters: 9 random + 1 check character, from a 32-letter alphabet with no
 * look-alikes (no 0, O, 1, I). 32^9 ≈ 3.5 × 10^13 serials (over 2 lakh seasons at
 * 15 crore pieces each); the check character catches every single-character typo
 * when a serial is typed in by hand from a damaged sticker.
 */
/** Secure random whole number in [0, max). Works in Node and in browsers (Web Crypto). 32 divides 2^32, so no bias. */
function randomInt(max: number): number {
  const a = new Uint32Array(1);
  globalThis.crypto.getRandomValues(a);
  return a[0]! % max;
}

export const ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';
const BASE = ALPHABET.length; // 32
export const SERIAL_LENGTH = 10;
export const QR_HOST = 'q.qapda.in';

function checkChar(body: string): string {
  // Luhn mod N (N = 32): detects every single-character error and almost every adjacent swap.
  let factor = 2;
  let sum = 0;
  for (let i = body.length - 1; i >= 0; i--) {
    const v = ALPHABET.indexOf(body.charAt(i));
    if (v < 0) throw new Error(`invalid character ${body.charAt(i)}`);
    let addend = factor * v;
    factor = factor === 2 ? 1 : 2;
    addend = Math.floor(addend / BASE) + (addend % BASE);
    sum += addend;
  }
  return ALPHABET.charAt((BASE - (sum % BASE)) % BASE);
}

export function newSerial(rand: (max: number) => number = randomInt): string {
  let body = '';
  for (let i = 0; i < SERIAL_LENGTH - 1; i++) body += ALPHABET.charAt(rand(BASE));
  return body + checkChar(body);
}

/** Normalises what a person typed (lower case, spaces, dashes) and checks the check character. */
export function normaliseSerial(input: string): string | null {
  const s = input.trim().toUpperCase().replace(/[\s-]/g, '');
  if (s.length !== SERIAL_LENGTH) return null;
  if ([...s].some((c) => !ALPHABET.includes(c))) return null;
  return checkChar(s.slice(0, -1)) === s.slice(-1) ? s : null;
}

export function isValidSerial(s: string): boolean {
  return normaliseSerial(s) === s;
}

/** A block of unique serials issued to a brand before printing (collision-checked by the database too). */
export function issueBlock(count: number, rand?: (max: number) => number): string[] {
  if (!Number.isInteger(count) || count < 1 || count > 100_000) throw new Error('block size must be 1–100,000');
  const out = new Set<string>();
  while (out.size < count) out.add(newSerial(rand));
  return [...out];
}

export function pieceUrl(serial: string): string {
  if (!isValidSerial(serial)) throw new Error('invalid serial');
  return `https://${QR_HOST}/p/${serial}`;
}

export function boxUrl(serial: string): string {
  if (!isValidSerial(serial)) throw new Error('invalid serial');
  return `https://${QR_HOST}/b/${serial}`;
}

/** Reads a scanned QR (link or bare serial). */
export function parseScan(text: string): { type: 'piece' | 'box'; serial: string } | null {
  const m = text.trim().match(/^(?:https?:\/\/)?q\.qapda\.in\/([pb])\/([A-Za-z0-9]+)\/?$/);
  if (m) {
    const serial = normaliseSerial(m[2] ?? '');
    return serial ? { type: m[1] === 'b' ? 'box' : 'piece', serial } : null;
  }
  const serial = normaliseSerial(text);
  return serial ? { type: 'piece', serial } : null;
}
