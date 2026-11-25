import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { CATALOG_SWITCHES } from '@qapda/catalog';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Button, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { BrandShell, brandContext, imageUrl, screenOn, SwitchedOff } from '../../lib/shell';

export const dynamic = 'force-dynamic';

interface Row { id: string; name: string; base_code: string; status: string; collection: string | null; tags: string[]; category: string | null; updated_at: string;
  skus: Array<{ mrp_status: string; stock: number }>; images: Array<{ path: string; position: number }> }

function state(r: Row): { label: string; tone: 'success' | 'warning' | 'danger' | 'neutral' } {
  if (r.status === 'live') return { label: 'Live', tone: 'success' };
  if (r.status === 'archived') return { label: 'Archived', tone: 'neutral' };
  if (r.skus.some((k) => k.mrp_status === 'rejected')) return { label: 'MRP rejected', tone: 'danger' };
  if (r.skus.some((k) => k.mrp_status === 'pending')) return { label: 'MRP awaiting QAPDA', tone: 'warning' };
  return { label: 'Draft', tone: 'neutral' };
}

export default async function Products({ searchParams }: { searchParams: Promise<{ q?: string; collection?: string; tag?: string }> }) {
  const ctx = await brandContext('/products');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'products')) redirect('/');
  if (!(await screenOn(CATALOG_SWITCHES.listing))) return <BrandShell ctx={ctx} active="/products"><SwitchedOff name="Products" /></BrandShell>;
  const { q = '', collection = '', tag = '' } = await searchParams;
  const sb = await serverSupabase();
  const { data } = await sb.schema('catalog').from('products')
    .select('id, name, base_code, status, collection, tags, category, updated_at, skus(mrp_status, stock), images(path, position)')
    .eq('org_id', ctx.brand.org_id).order('updated_at', { ascending: false });
  const all = (data ?? []) as Row[];
  const collections = [...new Set(all.map((r) => r.collection).filter(Boolean))] as string[];
  const tags = [...new Set(all.flatMap((r) => r.tags))];
  const needle = q.trim().toLowerCase();
  const rows = all.filter((r) => (!needle || r.name.toLowerCase().includes(needle) || r.base_code.toLowerCase().includes(needle))
    && (!collection || r.collection === collection) && (!tag || r.tags.includes(tag)));
  const approved = ctx.brand.status === 'approved';
  return (
    <BrandShell ctx={ctx} active="/products">
      <div className="flex flex-col gap-6">
        <div className="flex flex-wrap items-end justify-between gap-3">
          <div>
            <h1 className="text-2xl font-semibold">Products</h1>
            <p className="mt-1 text-muted-foreground">Each product holds its SKUs (colour × size) and how it is sold (selling units).</p>
          </div>
          {approved && <Button asChild><a href="/products/new">New product</a></Button>}
        </div>
        {!approved && <Card><CardHeader><CardTitle>Listing opens after approval</CardTitle><CardDescription>QAPDA is checking your KYC. You can list products once your brand is approved.</CardDescription></CardHeader></Card>}
        <form className="flex flex-wrap gap-2" action="/products">
          <input name="q" defaultValue={q} placeholder="Search name or code" aria-label="Search products" className="h-10 min-w-48 flex-1 rounded-md border border-border bg-card px-3" />
          <select name="collection" defaultValue={collection} aria-label="Collection" className="h-10 rounded-md border border-border bg-card px-2">
            <option value="">All collections</option>{collections.map((c) => <option key={c}>{c}</option>)}
          </select>
          <select name="tag" defaultValue={tag} aria-label="Tag" className="h-10 rounded-md border border-border bg-card px-2">
            <option value="">All tags</option>{tags.map((t) => <option key={t}>{t}</option>)}
          </select>
          <Button type="submit" variant="outline">Filter</Button>
        </form>
        <Card>
          <CardContent className="pt-5">
            {rows.length === 0 ? <p className="text-sm text-muted-foreground">{all.length ? 'No product matches.' : 'No products yet.'}</p> : (
              <ul className="divide-y divide-border">
                {rows.map((r) => {
                  const st = state(r);
                  const img = [...r.images].sort((a, b) => a.position - b.position)[0];
                  const stock = r.skus.reduce((a, k) => a + k.stock, 0);
                  return (
                    <li key={r.id}>
                      <a href={`/products/${r.id}`} className="flex items-center gap-3 py-3 hover:bg-muted">
                        {img ? <img src={imageUrl(img.path)} alt="" className="size-14 rounded-md object-cover" /> : <div className="size-14 rounded-md bg-muted" />}
                        <div className="min-w-0 flex-1">
                          <p className="font-medium">{r.name}</p>
                          <p className="text-sm text-muted-foreground">{r.base_code} · {r.skus.length} SKUs · {stock.toLocaleString('en-IN')} pcs{r.collection ? ` · ${r.collection}` : ''}</p>
                        </div>
                        <Badge tone={st.tone}>{st.label}</Badge>
                      </a>
                    </li>
                  );
                })}
              </ul>
            )}
          </CardContent>
        </Card>
      </div>
    </BrandShell>
  );
}
