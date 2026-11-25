/**
 * Product listing (PRD 15; reference screen docs/reference/product-creation-admin.html; decision 0008).
 * Codes, box types, pieces per box, box value and how many boxes stock can fill. Box availability mirrors the
 * database function catalog.unit_boxes_available exactly; nothing here is typed twice.
 */
import type { Paise } from '../../ledger/src/index';

export type ColourRule = 'buyer_picks_one' | 'brand_locks_set' | 'buyer_picks_several' | 'none';
export type SizeRule = 'brand_locks_ratio' | 'buyer_splits_total' | 'any_size_moq';
export type CodeStyle = 'initials' | 'short' | 'custom';

export const COLOUR_RULE_LABEL: Record<ColourRule, string> = {
  buyer_picks_one: 'Buyer picks one', brand_locks_set: 'You lock the set', buyer_picks_several: 'Buyer picks several', none: 'No colour',
};
export const SIZE_RULE_LABEL: Record<SizeRule, string> = {
  brand_locks_ratio: 'You lock the ratio', buyer_splits_total: 'Buyer splits a total', any_size_moq: 'Any size, MOQ only',
};

/** The 12 trade types (PRD 15.3): name and code suffix. */
export const TRADE_TYPES: Record<`${ColourRule}|${SizeRule}`, [string, string]> = {
  'buyer_picks_one|brand_locks_ratio': ['Solid pack', 'SP'], 'buyer_picks_one|buyer_splits_total': ['Solid pack, open sizes', 'SO'], 'buyer_picks_one|any_size_moq': ['Solid loose', 'SL'],
  'brand_locks_set|brand_locks_ratio': ['Assorted pack', 'AP'], 'brand_locks_set|buyer_splits_total': ['Assorted, open sizes', 'AO'], 'brand_locks_set|any_size_moq': ['Assorted loose', 'AL'],
  'buyer_picks_several|brand_locks_ratio': ['Buyer-assorted pack', 'BP'], 'buyer_picks_several|buyer_splits_total': ['Buyer-assorted, open sizes', 'BO'], 'buyer_picks_several|any_size_moq': ['Fully loose', 'BL'],
  'none|brand_locks_ratio': ['Size set', 'SS'], 'none|buyer_splits_total': ['Open size set', 'SZ'], 'none|any_size_moq': ['Loose (MOQ)', 'LS'],
};

export interface Colour { name: string; hex: string; code: string }
/** Starting palette (reference screen); brands add their own colours. */
export const DEFAULT_COLOURS: Colour[] = [
  { name: 'White', hex: '#f2f2ef', code: 'WHT' }, { name: 'Black', hex: '#2c2c2a', code: 'BLK' }, { name: 'Skin', hex: '#e8c4a0', code: 'SKN' },
  { name: 'Neon', hex: '#c6ff00', code: 'NEO' }, { name: 'Beige', hex: '#d9c7a7', code: 'BEI' }, { name: 'Green', hex: '#2e7d32', code: 'GRN' },
  { name: 'Red', hex: '#c62828', code: 'RED' }, { name: 'Navy', hex: '#1a237e', code: 'NVY' }, { name: 'Grey Melange', hex: '#9e9e93', code: 'GRM' },
];
export const DEFAULT_SIZES = ['S', 'M', 'L', 'XL', '2XL', '3XL', '4XL', '5XL'];

const cleanCode = (s: string) => s.toUpperCase().replace(/[^A-Z0-9]+/g, '-').replace(/^-+|-+$/g, '');

/** Base code from the product name (PRD 15.2): Initials "CCT", Short words "COL-CLA-TRU", or custom. */
export function baseCode(name: string, style: CodeStyle, custom = '', brand = '', brandPrefix = false): string {
  const words = name.trim().split(/\s+/).filter(Boolean);
  const core = style === 'custom' ? cleanCode(custom) || 'STYLE'
    : style === 'initials' ? words.map((w) => w[0]).join('').toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 6) || 'PRD'
    : words.map((w) => w.slice(0, 3).toUpperCase().replace(/[^A-Z0-9]/g, '')).filter(Boolean).join('-') || 'PRD';
  const b = brand.trim().slice(0, 3).toUpperCase().replace(/[^A-Z0-9]/g, '');
  return brandPrefix && b ? `${b}-${core}` : core;
}

/** Child SKU code: BASE-COLOUR-SIZE (or BASE-SIZE without colours). */
export function skuCode(base: string, colourCode: string | null, size: string): string {
  return [base, colourCode, cleanCode(size)].filter(Boolean).join('-');
}

/** A new colour's 3-letter code, made unique against the codes already used. */
export function colourCodeFor(name: string, used: string[]): string {
  let code = name.toUpperCase().replace(/[^A-Z]/g, '').slice(0, 3).padEnd(3, 'X');
  let n = 1;
  while (used.includes(code)) code = code.slice(0, 2) + String(++n % 10);
  return code;
}

export interface SkuLine { colour: string | null; size: string; mrp_paise: Paise; brand_rate_paise: Paise; stock: number }
export interface RuleDetail { locked_colours?: string[]; min_colours?: number; ratio?: Record<string, number>; per_colour?: number; moq?: number }
export interface UnitRules { colour_rule: ColourRule; size_rule: SizeRule; rule_detail: RuleDetail }

export const effectiveColourRule = (u: UnitRules, hasColours: boolean): ColourRule => (hasColours ? u.colour_rule : 'none');

export function tradeType(u: UnitRules, hasColours: boolean): { name: string; code: string } {
  const [name, code] = TRADE_TYPES[`${effectiveColourRule(u, hasColours)}|${u.size_rule}`];
  return { name, code };
}

/** How many colours one box holds. */
export function coloursPerBox(u: UnitRules, hasColours: boolean, allColours: string[]): number {
  const cr = effectiveColourRule(u, hasColours);
  if (cr === 'none' || cr === 'buyer_picks_one') return 1;
  if (cr === 'brand_locks_set') return Math.max((u.rule_detail.locked_colours ?? []).length, 1);
  return Math.max(u.rule_detail.min_colours ?? 2, 1);
}

/** Pieces in one box (PRD 15.3). */
export function piecesPerBox(u: UnitRules, hasColours: boolean, sizes: string[], allColours: string[]): number {
  if (u.size_rule === 'any_size_moq') return Math.max(u.rule_detail.moq ?? 0, 0);
  const perColour = u.size_rule === 'brand_locks_ratio'
    ? sizes.reduce((a, s) => a + Math.max(u.rule_detail.ratio?.[s] ?? 0, 0), 0)
    : Math.max(u.rule_detail.per_colour ?? 0, 0);
  return perColour * coloursPerBox(u, hasColours, allColours);
}

function scopeColours(u: UnitRules, hasColours: boolean, allColours: string[]): (string | null)[] {
  const cr = effectiveColourRule(u, hasColours);
  if (cr === 'none') return [null];
  if (cr === 'brand_locks_set') return u.rule_detail.locked_colours ?? [];
  return allColours;
}

const stockOf = (skus: SkuLine[], colour: string | null, size?: string) =>
  skus.filter((k) => (colour === null || k.colour === colour) && (size === undefined || k.size === size)).reduce((a, k) => a + k.stock, 0);

/** Complete boxes current stock can fill — same rules as catalog.unit_boxes_available. */
export function boxesAvailable(u: UnitRules, hasColours: boolean, skus: SkuLine[], allColours: string[]): number {
  const scope = scopeColours(u, hasColours, allColours);
  if (!scope.length) return 0;
  if (u.size_rule === 'any_size_moq') {
    const total = scope.reduce((a, c) => a + stockOf(skus, c), 0);
    return Math.floor(total / Math.max(u.rule_detail.moq ?? 0, 1));
  }
  const per = scope.map((c) => {
    if (u.size_rule === 'brand_locks_ratio') {
      const r = Object.entries(u.rule_detail.ratio ?? {}).filter(([, v]) => v > 0);
      return r.length ? Math.min(...r.map(([s, v]) => Math.floor(stockOf(skus, c, s) / v))) : 0;
    }
    return Math.floor(stockOf(skus, c) / Math.max(u.rule_detail.per_colour ?? 0, 1));
  });
  const cr = effectiveColourRule(u, hasColours);
  if (cr === 'brand_locks_set') return Math.min(...per);
  const total = per.reduce((a, b) => a + b, 0);
  if (cr === 'buyer_picks_several') return Math.floor(total / Math.max(u.rule_detail.min_colours ?? 2, 1));
  return total;
}

/**
 * Box value at MRP (what it uses of a franchisee's limit; PRD 18.1). Exact for locked boxes; for buyer-decided boxes
 * it is an estimate from average MRPs until the buyer chooses (`exact` false). No pack discount (decision 0008).
 */
export function boxValueAtMrp(u: UnitRules, hasColours: boolean, skus: SkuLine[], sizes: string[], allColours: string[]): { paise: Paise; exact: boolean } {
  const mrp = (c: string | null, s: string) => skus.find((k) => (c === null || k.colour === c) && k.size === s)?.mrp_paise ?? 0;
  const avg = (xs: number[]) => (xs.length ? Math.round(xs.reduce((a, b) => a + b, 0) / xs.length) : 0);
  const scope = scopeColours(u, hasColours, allColours);
  const cr = effectiveColourRule(u, hasColours);
  if (u.size_rule === 'any_size_moq') {
    return { paise: (u.rule_detail.moq ?? 0) * avg(scope.flatMap((c) => sizes.map((s) => mrp(c, s))).filter((x) => x > 0)), exact: false };
  }
  const perColour = (c: string | null) => u.size_rule === 'brand_locks_ratio'
    ? sizes.reduce((a, s) => a + (u.rule_detail.ratio?.[s] ?? 0) * mrp(c, s), 0)
    : (u.rule_detail.per_colour ?? 0) * avg(sizes.map((s) => mrp(c, s)).filter((x) => x > 0));
  if (cr === 'brand_locks_set' || cr === 'none') {
    return { paise: scope.reduce((a, c) => a + perColour(c), 0), exact: u.size_rule === 'brand_locks_ratio' };
  }
  const values = scope.map(perColour);
  const exact = u.size_rule === 'brand_locks_ratio' && values.every((v) => v === values[0]);
  return { paise: avg(values) * coloursPerBox(u, hasColours, allColours), exact };
}

/** Plain-words description of a box's rules. */
export function ruleText(u: UnitRules, hasColours: boolean): string {
  const cr = effectiveColourRule(u, hasColours);
  const c = cr === 'none' ? 'No colour' : cr === 'buyer_picks_one' ? 'Colour-wise' : cr === 'brand_locks_set' ? 'Colour set fixed' : `Buyer picks ${u.rule_detail.min_colours ?? 2}+ colours`;
  const s = u.size_rule === 'brand_locks_ratio' ? 'size ratio fixed' : u.size_rule === 'buyer_splits_total' ? `buyer splits ${u.rule_detail.per_colour ?? 0} per colour` : `any size, MOQ ${u.rule_detail.moq ?? 0}`;
  return `${c}, ${s}`;
}

export interface ProductDraft {
  name: string; base_code: string; category: string | null; hsn: string; gst_bps: number; has_colours: boolean;
  sizes: string[]; colours: Colour[]; skus: Array<SkuLine & { code: string }>;
  units: Array<UnitRules & { code: string }>; images: Array<{ colour_tag: string }>;
}

/** Problems shown while editing (PRD 15.6). The database checks the same rules again on save and publish. */
export function draftProblems(d: ProductDraft): { blocking: string[]; warnings: string[] } {
  const blocking: string[] = [];
  const warnings: string[] = [];
  if (!d.name.trim()) blocking.push('Enter a product name');
  if (!d.sizes.length) blocking.push('Choose at least one size');
  if (d.has_colours && !d.colours.length) blocking.push('Choose at least one colour, or answer “No” to colours');
  const seen = new Set<string>();
  for (const k of d.skus) {
    if (seen.has(k.code)) blocking.push(`Duplicate SKU code ${k.code}`);
    seen.add(k.code);
    if (k.mrp_paise <= 0) blocking.push(`${k.code}: enter the MRP`);
    else if (k.brand_rate_paise <= 0) blocking.push(`${k.code}: enter your rate`);
    else if (k.brand_rate_paise * 2 > k.mrp_paise) blocking.push(`${k.code}: your rate cannot be more than 50% of MRP`);
  }
  if (!/^\d{4,8}$/.test(d.hsn.trim())) warnings.push('HSN code (4–8 digits) is needed before going live');
  if (!(d.gst_bps > 0)) warnings.push('GST % is needed before going live');
  if (!d.category) warnings.push('Choose a category before going live');
  if (!d.images.length) warnings.push('Add at least one image before going live');
  if (d.has_colours) {
    const missing = d.colours.filter((c) => !d.images.some((i) => i.colour_tag === c.name)).map((c) => c.name);
    if (d.images.length && missing.length) warnings.push(`No image tagged for ${missing.join(', ')} — they show the primary image`);
  }
  if (!d.units.length) warnings.push('Add a selling unit before going live');
  for (const u of d.units) {
    const colours = d.colours.map((c) => c.name);
    if (piecesPerBox(u, d.has_colours, d.sizes, colours) <= 0) blocking.push(`Selling unit ${u.code}: it holds no pieces`);
    else if (boxesAvailable(u, d.has_colours, d.skus, colours) < 1) warnings.push(`Selling unit ${u.code}: stock cannot fill one box yet`);
  }
  return { blocking, warnings };
}
