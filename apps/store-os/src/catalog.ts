import type { CartSku, CartUnit } from '@qapda/orders';
import { supabase, supabaseUrl } from './supabase';

export const imageUrl = (path: string) => `${supabaseUrl}/storage/v1/object/public/product-images/${path}`;

export interface CatalogProduct { id: string; name: string; org_id: string; category: string | null; brand_name: string; image: string | null; from_mrp: number; units: number }

export async function loadCatalogue(): Promise<{ brands: Array<{ id: string; name: string }>; products: CatalogProduct[] }> {
  const [{ data: brands }, { data: products }] = await Promise.all([
    supabase.schema('catalog').rpc('live_brands'),
    supabase.schema('catalog').from('products').select('id, name, org_id, category, skus(mrp_paise), images(path, position), selling_units(id)').eq('status', 'live').order('name'),
  ]);
  const names = new Map(((brands ?? []) as Array<{ id: string; name: string }>).map((b) => [b.id, b.name]));
  return {
    brands: (brands ?? []) as Array<{ id: string; name: string }>,
    products: ((products ?? []) as Array<{ id: string; name: string; org_id: string; category: string | null; skus: Array<{ mrp_paise: number }>; images: Array<{ path: string; position: number }>; selling_units: Array<{ id: string }> }>)
      .filter((p) => p.skus.length && p.selling_units.length)
      .map((p) => ({ id: p.id, name: p.name, org_id: p.org_id, category: p.category, brand_name: names.get(p.org_id) ?? 'Brand',
        image: [...p.images].sort((a, b) => a.position - b.position)[0]?.path ?? null,
        from_mrp: Math.min(...p.skus.map((k) => k.mrp_paise)), units: p.selling_units.length })),
  };
}

export interface ProductDetail { id: string; name: string; description: string | null; category: string | null; brand_name: string; has_colours: boolean;
  sizes: string[]; colours: Array<{ name: string; hex: string }>; images: Array<{ path: string; colour_tag: string }>; skus: CartSku[]; units: CartUnit[] }

export async function loadProduct(id: string): Promise<ProductDetail | null> {
  const [{ data: p }, { data: brands }] = await Promise.all([
    supabase.schema('catalog').from('products').select('id, name, description, category, org_id, has_colours, sizes, colours, images(path, colour_tag, position), skus(id, code, colour, size, mrp_paise, stock), selling_units(id, code, name, colour_rule, size_rule, rule_detail, pieces_per_box, position)').eq('id', id).maybeSingle(),
    supabase.schema('catalog').rpc('live_brands'),
  ]);
  if (!p) return null;
  const row = p as unknown as { id: string; name: string; description: string | null; category: string | null; org_id: string; has_colours: boolean; sizes: string[];
    colours: Array<{ name: string; hex: string }>; images: Array<{ path: string; colour_tag: string; position: number }>; skus: CartSku[];
    selling_units: Array<Omit<CartUnit, 'product_id' | 'product_name' | 'brand_id' | 'brand_name' | 'has_colours'> & { position: number }> };
  const brand = ((brands ?? []) as Array<{ id: string; name: string }>).find((b) => b.id === row.org_id)?.name ?? 'Brand';
  return {
    id: row.id, name: row.name, description: row.description, category: row.category, brand_name: brand, has_colours: row.has_colours,
    sizes: row.sizes, colours: row.colours, images: [...row.images].sort((a, b) => a.position - b.position), skus: row.skus,
    units: [...row.selling_units].sort((a, b) => a.position - b.position).map((u) => ({ ...u, product_id: row.id, product_name: row.name, brand_id: row.org_id, brand_name: brand, has_colours: row.has_colours })),
  };
}
