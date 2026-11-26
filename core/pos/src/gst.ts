/**
 * GST inside a GST-inclusive shop price (MRP includes all taxes). Same arithmetic as the database's pos.gst_split:
 * the taxable value is rounded half up; the tax is split CGST / SGST (walk-in sale = within the state), and CGST
 * takes the odd paisa. Everything in whole paise.
 */
import type { Paise } from '../../ledger/src/index';

export interface GstSplit { taxable: Paise; cgst: Paise; sgst: Paise }

export function gstSplit(price: Paise, gstBps: number): GstSplit {
  if (!Number.isInteger(price) || price <= 0) throw new Error('price must be whole paise above zero');
  if (!Number.isInteger(gstBps) || gstBps < 0 || gstBps > 2800) throw new Error('GST must be 0–28%');
  const d = 10000 + gstBps;
  const taxable = Math.floor((price * 20000 + d) / (2 * d));
  const tax = price - taxable;
  return { taxable, cgst: Math.ceil(tax / 2), sgst: Math.floor(tax / 2) };
}

/** Indian financial year label (April–March, IST), as on invoice numbers: 26 Nov 2026 → "2627". */
export function financialYear(at: Date = new Date()): string {
  const ist = new Date(at.getTime() + 330 * 60000);
  const y = ist.getUTCFullYear() - (ist.getUTCMonth() < 3 ? 1 : 0);
  return String(y % 100).padStart(2, '0') + String((y + 1) % 100).padStart(2, '0');
}

/** Amount in words for the invoice, Indian system: 129900 → "Rupees One Thousand Two Hundred Ninety-Nine Only". */
export function rupeesInWords(p: Paise): string {
  const ones = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve', 'Thirteen',
    'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
  const tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
  const two = (n: number) => (n < 20 ? ones[n]! : tens[Math.floor(n / 10)]! + (n % 10 ? '-' + ones[n % 10] : ''));
  const three = (n: number) => [n >= 100 ? ones[Math.floor(n / 100)] + ' Hundred' : '', n % 100 ? two(n % 100) : ''].filter(Boolean).join(' ');
  const words = (n: number): string => {
    if (n === 0) return 'Zero';
    const parts: string[] = [];
    const crore = Math.floor(n / 1e7), lakh = Math.floor((n % 1e7) / 1e5), thousand = Math.floor((n % 1e5) / 1000), rest = n % 1000;
    if (crore) parts.push(words(crore) + ' Crore');
    if (lakh) parts.push(two(lakh) + ' Lakh');
    if (thousand) parts.push(two(thousand) + ' Thousand');
    if (rest) parts.push(three(rest));
    return parts.join(' ');
  };
  const r = Math.floor(p / 100), ps = p % 100;
  return `Rupees ${words(r)}${ps ? ` and ${two(ps)} Paise` : ''} Only`;
}
