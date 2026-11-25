import 'server-only';
import type { CodeStyle, Colour, ColourRule, CompetitorRef, RuleDetail, SizeRule } from '@qapda/catalog';
import { serverSupabase } from '@qapda/supabase/server';
import type { Category, EditorOptions, EditorState, GridCell } from './editor';

const rupees = (p: number) => (p % 100 ? (p / 100).toFixed(2) : String(p / 100));
const gstText = (bps: number) => (bps ? (bps % 100 ? (bps / 100).toFixed(2).replace(/0$/, '') : String(bps / 100)) : '');

export const EMPTY: EditorState = {
  status: 'draft', name: '', code_style: 'initials', custom_base: '', brand_prefix: false, sub_brand: '', collection: '', tags: [],
  category: '', description: '', hsn: '', gst: '5', try_and_buy: false, has_colours: true, sizes: ['S', 'M', 'L', 'XL'],
  colours: [], grid: {}, images: [], units: [], refs: [],
};

/** Options for the editor: QAPDA's categories and what this brand already uses (collections, tags, colours). */
export async function editorOptions(orgId: string, brandName: string, productId?: string): Promise<EditorOptions> {
  const sb = await serverSupabase();
  const [{ data: cats }, { data: prods }] = await Promise.all([
    sb.schema('catalog').from('categories').select('name, returnable, try_and_buy_allowed, note').order('sort'),
    sb.schema('catalog').from('products').select('collection, tags, sub_brand, colours').eq('org_id', orgId),
  ]);
  const ps = (prods ?? []) as Array<{ collection: string | null; tags: string[]; sub_brand: string | null; colours: Colour[] }>;
  let blockers: string[] = [];
  if (productId) {
    const { data } = await sb.schema('catalog').rpc('publish_blockers', { pid: productId });
    blockers = (data as string[]) ?? [];
  }
  return {
    orgId, brandName, categories: (cats ?? []) as Category[],
    collections: [...new Set(ps.map((p) => p.collection).filter(Boolean))] as string[],
    tags: [...new Set(['Mens', 'Womens', 'Kids', 'Cotton', 'Fast moving', 'New launch', ...ps.flatMap((p) => p.tags)])],
    subBrands: [...new Set(ps.map((p) => p.sub_brand).filter(Boolean))] as string[],
    colours: ps.flatMap((p) => p.colours ?? []),
    supabaseUrl: process.env.SUPABASE_URL ?? '', blockers,
  };
}

interface ProductRow {
  id: string; status: string; name: string; base_code: string; code_style: CodeStyle; brand_prefix: boolean; sub_brand: string | null;
  collection: string | null; tags: string[]; category: string | null; description: string | null; hsn: string; gst_bps: number;
  try_and_buy: boolean; has_colours: boolean; sizes: string[]; colours: Colour[]; competitor_refs: CompetitorRef[];
}

export async function loadProduct(orgId: string, id: string): Promise<EditorState | null> {
  const sb = await serverSupabase();
  const { data: p } = await sb.schema('catalog').from('products').select('*').eq('id', id).eq('org_id', orgId).maybeSingle<ProductRow>();
  if (!p) return null;
  const [{ data: skus }, { data: units }, { data: images }] = await Promise.all([
    sb.schema('catalog').from('skus').select('code, colour, size, mrp_paise, brand_rate_paise, stock, mrp_status, mrp_note').eq('product_id', id),
    sb.schema('catalog').from('selling_units').select('id, name, code, colour_rule, size_rule, rule_detail, pack_image, position').eq('product_id', id).order('position'),
    sb.schema('catalog').from('images').select('path, colour_tag, position').eq('product_id', id).order('position'),
  ]);
  const colourCode = (name: string | null) => p.colours.find((c) => c.name === name)?.code ?? null;
  const grid: Record<string, GridCell> = {};
  for (const k of (skus ?? []) as Array<{ code: string; colour: string | null; size: string; mrp_paise: number; brand_rate_paise: number; stock: number; mrp_status: string; mrp_note: string | null }>) {
    const auto = [p.base_code, colourCode(k.colour), k.size.toUpperCase().replace(/[^A-Z0-9]+/g, '-')].filter(Boolean).join('-');
    grid[`${k.colour ?? '-'}|${k.size}`] = { code: k.code === auto ? '' : k.code, mrp: rupees(k.mrp_paise), rate: rupees(k.brand_rate_paise), stock: String(k.stock), status: k.mrp_status, note: k.mrp_note };
  }
  const custom = p.code_style === 'custom' ? (p.brand_prefix ? p.base_code.split('-').slice(1).join('-') : p.base_code) : '';
  return {
    id: p.id, status: p.status, name: p.name, code_style: p.code_style, custom_base: custom, brand_prefix: p.brand_prefix,
    sub_brand: p.sub_brand ?? '', collection: p.collection ?? '', tags: p.tags, category: p.category ?? '', description: p.description ?? '',
    hsn: p.hsn, gst: gstText(p.gst_bps), try_and_buy: p.try_and_buy, has_colours: p.has_colours, sizes: p.sizes, colours: p.colours,
    grid, refs: p.competitor_refs ?? [],
    images: ((images ?? []) as Array<{ path: string; colour_tag: string }>).map(({ path, colour_tag }) => ({ path, colour_tag })),
    units: ((units ?? []) as Array<{ id: string; name: string | null; code: string; colour_rule: ColourRule; size_rule: SizeRule; rule_detail: RuleDetail; pack_image: string | null }>)
      .map((u) => ({ id: u.id, name: u.name ?? '', code: u.code, colour_rule: u.colour_rule, size_rule: u.size_rule, rule_detail: u.rule_detail, pack_image: u.pack_image })),
  };
}
