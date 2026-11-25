import { describe, it, expect } from 'vitest';
import {
  baseCode, skuCode, colourCodeFor, tradeType, piecesPerBox, boxesAvailable, boxValueAtMrp, draftProblems, ruleText,
  parseCsv, readBulkCsv, rupeesTextToPaise, BULK_TEMPLATE, type SkuLine, type UnitRules,
} from './src';

// Same example as db/tests/checks_0012.sql: White S10 M20 L5 (MRP ₹300), Black S4 M8 L0 (MRP ₹320).
const colours = ['White', 'Black'];
const sizes = ['S', 'M', 'L'];
const stock: Record<string, number> = { 'White|S': 10, 'White|M': 20, 'White|L': 5, 'Black|S': 4, 'Black|M': 8, 'Black|L': 0 };
const skus: SkuLine[] = colours.flatMap((c) => sizes.map((s) => ({ colour: c, size: s, mrp_paise: c === 'White' ? 30000 : 32000, brand_rate_paise: 12000, stock: stock[`${c}|${s}`]! })));
const U = (colour_rule: UnitRules['colour_rule'], size_rule: UnitRules['size_rule'], rule_detail: UnitRules['rule_detail']): UnitRules => ({ colour_rule, size_rule, rule_detail });
const units = {
  AP: U('brand_locks_set', 'brand_locks_ratio', { locked_colours: ['White', 'Black'], ratio: { S: 1, M: 2, L: 1 } }),
  SP: U('buyer_picks_one', 'brand_locks_ratio', { ratio: { S: 1, M: 2, L: 1 } }),
  BP: U('buyer_picks_several', 'brand_locks_ratio', { min_colours: 2, ratio: { S: 1, M: 1 } }),
  SO: U('buyer_picks_one', 'buyer_splits_total', { per_colour: 6 }),
  AL: U('brand_locks_set', 'any_size_moq', { locked_colours: ['White'], moq: 12 }),
  BL: U('buyer_picks_several', 'any_size_moq', { min_colours: 2, moq: 10 }),
  SS: U('none', 'brand_locks_ratio', { ratio: { S: 1, M: 1 } }),
};

describe('codes (PRD 15.2)', () => {
  it('build base and SKU codes from the name', () => {
    expect(baseCode('Colin Classic Trunk', 'initials')).toBe('CCT');
    expect(baseCode('Colin Classic Trunk', 'short')).toBe('COL-CLA-TRU');
    expect(baseCode('Colin Classic Trunk', 'custom', 'cln trk')).toBe('CLN-TRK');
    expect(baseCode('Colin Classic Trunk', 'custom', 'cln-trk', 'Colin', true)).toBe('COL-CLN-TRK');
    expect(skuCode('CLN-TRK', 'WHT', 'm')).toBe('CLN-TRK-WHT-M');
    expect(skuCode('CLN-TRK', null, 'Free Size')).toBe('CLN-TRK-FREE-SIZE');
    expect(colourCodeFor('Maroon', ['MAR'])).toBe('MA2');
  });
  it('name the 12 trade types; without colours only the size rule counts', () => {
    expect(tradeType(units.AP, true)).toEqual({ name: 'Assorted pack', code: 'AP' });
    expect(tradeType(units.SO, true).code).toBe('SO');
    expect(tradeType(units.AP, false)).toEqual({ name: 'Size set', code: 'SS' });
    expect(ruleText(units.BP, true)).toBe('Buyer picks 2+ colours, size ratio fixed');
  });
});

describe('boxes (PRD 15.3) — must match catalog.unit_boxes_available', () => {
  it('pieces per box', () => {
    expect(piecesPerBox(units.AP, true, sizes, colours)).toBe(8);
    expect(piecesPerBox(units.SP, true, sizes, colours)).toBe(4);
    expect(piecesPerBox(units.BP, true, sizes, colours)).toBe(4);
    expect(piecesPerBox(units.SO, true, sizes, colours)).toBe(6);
    expect(piecesPerBox(units.AL, true, sizes, colours)).toBe(12);
    expect(piecesPerBox(units.SS, true, sizes, colours)).toBe(2);
  });
  it('boxes current stock can fill', () => {
    expect(boxesAvailable(units.AP, true, skus, colours)).toBe(0); // Black L is out → no locked set
    expect(boxesAvailable(units.SP, true, skus, colours)).toBe(5); // White 5 + Black 0
    expect(boxesAvailable(units.BP, true, skus, colours)).toBe(7); // (10 + 4) / 2
    expect(boxesAvailable(units.SO, true, skus, colours)).toBe(7); // 35/6=5 + 12/6=2
    expect(boxesAvailable(units.AL, true, skus, colours)).toBe(2); // 35/12
    expect(boxesAvailable(units.BL, true, skus, colours)).toBe(4); // 47/10
    expect(boxesAvailable(units.SS, true, skus, colours)).toBe(14); // min(14/1, 28/1)
  });
  it('box value at MRP, no pack discount (decision 0008)', () => {
    expect(boxValueAtMrp(units.AP, true, skus, sizes, colours)).toEqual({ paise: 248000, exact: true });
    expect(boxValueAtMrp(units.SP, true, skus, sizes, colours)).toEqual({ paise: 124000, exact: false });
    expect(boxValueAtMrp(units.AL, true, skus, sizes, colours)).toEqual({ paise: 360000, exact: false });
  });
});

describe('listing checks (PRD 15.6)', () => {
  const base = { name: 'Trunk', base_code: 'TRK', category: 'Innerwear', hsn: '6107', gst_bps: 500, has_colours: true, sizes,
    colours: [{ name: 'White', hex: '#fff', code: 'WHT' }, { name: 'Black', hex: '#000', code: 'BLK' }],
    skus: skus.map((k) => ({ ...k, code: skuCode('TRK', k.colour === 'White' ? 'WHT' : 'BLK', k.size) })),
    units: [{ ...units.SP, code: 'TRK-SP' }], images: [{ colour_tag: 'All' }] };
  it('a complete product has nothing blocking', () => {
    expect(draftProblems(base).blocking).toEqual([]);
    expect(draftProblems(base).warnings).toEqual(['No image tagged for White, Black — they show the primary image']);
  });
  it('blocks duplicates and a rate above half the MRP; warns about what stops going live', () => {
    const bad = { ...base, hsn: '', images: [], units: [{ ...units.AP, code: 'TRK-AP' }],
      skus: [...base.skus, { ...base.skus[0]!, brand_rate_paise: 15001 }] };
    const p = draftProblems(bad);
    expect(p.blocking).toContain('Duplicate SKU code TRK-WHT-S');
    expect(p.blocking).toContain('TRK-WHT-S: your rate cannot be more than 50% of MRP');
    expect(p.warnings).toEqual(expect.arrayContaining(['HSN code (4–8 digits) is needed before going live', 'Add at least one image before going live', 'Selling unit TRK-AP: stock cannot fill one box yet']));
  });
});

describe('bulk CSV (PRD 15.5)', () => {
  it('reads quoted fields, commas and line breaks inside quotes', () => {
    expect(parseCsv('a,"b, c","say ""hi""\nthere"\r\n1,2,3\n')).toEqual([['a', 'b, c', 'say "hi"\nthere'], ['1', '2', '3']]);
    expect(rupeesTextToPaise('1,299.50')).toBe(129950);
    expect(rupeesTextToPaise('₹349')).toBe(34900);
    expect(rupeesTextToPaise('3.999')).toBeNull();
  });
  it('the template reads back as one product with 3 SKUs', () => {
    const r = readBulkCsv(BULK_TEMPLATE, ['Innerwear', 'Topwear']);
    expect(r.errors).toEqual([]);
    expect(r.products).toHaveLength(1);
    expect(r.products[0]!.product.skus.map((k) => k.code)).toEqual(['CLN-TRK-WHT-M', 'CLN-TRK-WHT-L', 'CLN-TRK-BLK-M']);
    expect(r.products[0]!.product).toMatchObject({ gst_bps: 500, tags: ['Mens', 'Cotton'], colours: [{ name: 'White', code: 'WHT' }, { name: 'Black', code: 'BLK' }] });
  });
  it('reports each bad row with its spreadsheet row number and keeps the good ones', () => {
    const csv = BULK_TEMPLATE
      + 'Colin Classic Trunk,CLN-TRK,Innerwear,,,,6107,5,,White,WHT,XL,,349,200,10\r\n'   // rate > 50%
      + 'Loria Vest,LOR-VST,Shoes,,,,6109,5,,,,M,,299,100,5\r\n'                          // unknown category
      + 'Loria Vest,LOR-VST,Topwear,,,,61,5,,,,M,,299,100,5\r\n'                          // bad HSN
      + 'Loria Vest,LOR-VST,Topwear,,,,6109,5,,,,L,,299,100,5\r\n';                       // good
    const r = readBulkCsv(csv, ['Innerwear', 'Topwear']);
    expect(r.errors.map((e) => e.row)).toEqual([5, 6, 7]);
    expect(r.errors[0]!.message).toMatch(/50%/);
    expect(r.errors[1]!.message).toMatch(/Unknown category "Shoes"/);
    expect(r.products.map((p) => [p.product.base_code, p.product.skus.length])).toEqual([['CLN-TRK', 3], ['LOR-VST', 1]]);
    expect(r.products[1]!.product.has_colours).toBe(false);
  });
  it('refuses a file without the required columns', () => {
    expect(readBulkCsv('name,price\nx,1', ['Topwear']).errors[0]!.message).toMatch(/Missing columns/);
  });
});
