import { describe, it, expect } from 'vitest';
import { PDFDocument } from 'pdf-lib';
import { A4_24, shopLabelPdf } from './src';

describe('shopLabelPdf (own products)', () => {
  it('one roll label per piece', async () => {
    const pdf = await PDFDocument.load(await shopLabelPdf([{ code: 'S3K9ABCD', name: 'Cotton socks', pricePaise: 9900, variant: 'Black · Free' },
      { code: '8901234567890', name: 'Leather belt', pricePaise: 49900 }]));
    expect(pdf.getPageCount()).toBe(2);
  });
  it('30 labels on A4 take two sheets', async () => {
    const many = Array.from({ length: 30 }, () => ({ code: 'S3K9ABCD', name: 'Socks', pricePaise: 9900 }));
    expect((await PDFDocument.load(await shopLabelPdf(many, A4_24))).getPageCount()).toBe(2);
  });
  it('refuses a bad code or no price', async () => {
    await expect(shopLabelPdf([{ code: 'bad code', name: 'x', pricePaise: 100 }])).rejects.toThrow();
    await expect(shopLabelPdf([{ code: 'ABCD', name: 'x', pricePaise: 0 }])).rejects.toThrow();
    await expect(shopLabelPdf([])).rejects.toThrow();
  });
});
