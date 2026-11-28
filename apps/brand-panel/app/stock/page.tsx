import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import type { ConsignmentRow } from '@qapda/inventory-qr';
import { formatINR } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { BrandShell, brandContext } from '../../lib/shell';

export const dynamic = 'force-dynamic';

export default async function Stock() {
  const ctx = await brandContext('/stock');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'stock')) redirect('/');
  const sb = await serverSupabase();
  const { data, error } = await sb.schema('inventory').rpc('consignment', { brand: ctx.brand.org_id });
  const rows = (data ?? []) as ConsignmentRow[];
  const sum = (k: keyof ConsignmentRow) => rows.reduce((a, r) => a + (r[k] as number), 0);
  return (
    <BrandShell ctx={ctx} active="/stock">
      <div className="flex max-w-5xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Consignment stock</h1>
          <p className="mt-1 text-muted-foreground">Your pieces at each shop (PRD 19.5). Shops can return pieces for 30 days from receipt; after day 30 you are owed your rate for every piece they keep, paid in the weekly settlement.</p>
        </div>
        {error && <p className="text-danger">{error.message}</p>}
        <Card>
          <CardHeader>
            <CardTitle>{sum('pieces')} pieces at {rows.filter((r) => r.pieces > 0).length} shops · {formatINR(sum('brand_paise'))} at your rate</CardTitle>
            <CardDescription>{formatINR(sum('mrp_paise'))} at MRP · {sum('closing')} closing for return within 5 days · {sum('past30')} past day 30 · {sum('sold')} sold · {sum('on_the_way')} on the way</CardDescription>
          </CardHeader>
          <CardContent>
            <table className="w-full text-sm">
              <thead className="text-left text-muted-foreground"><tr><th className="py-1">Shop</th><th>On shelf</th><th>At your rate</th><th>Returnable</th><th>Closing</th><th>Past 30 d</th><th>Sold</th><th>On the way</th></tr></thead>
              <tbody>{rows.map((r) => (
                <tr key={r.shop_id} className="border-t border-border"><td className="py-1.5">{r.shop}</td><td>{r.pieces}</td><td>{formatINR(r.brand_paise)}</td><td>{r.returnable}</td>
                  <td>{r.closing}</td><td>{r.past30}</td><td>{r.sold}</td><td>{r.on_the_way}</td></tr>
              ))}</tbody>
            </table>
          </CardContent>
        </Card>
      </div>
    </BrandShell>
  );
}
