import { formatINR } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import type { StockAgeRow } from '@qapda/inventory-qr';
import { AdminShell, staffSession } from '../../lib/shell';

export const dynamic = 'force-dynamic';

export default async function StockAge() {
  const s = await staffSession('/stock-age');
  const sb = await serverSupabase();
  const { data, error } = await sb.schema('inventory').rpc('stock_age');
  const rows = (data ?? []) as StockAgeRow[];
  return (
    <AdminShell s={s} active="/stock-age">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Stock age</h1>
          <p className="mt-1 text-muted-foreground">Brand pieces on shop shelves by days since receipt (PRD 19.5). Day 25–30: the shop should return or replace slow pieces now; past 30: no longer returnable, the brand is owed.</p>
        </div>
        {error && <p className="text-danger">{error.message}</p>}
        <Card>
          <CardHeader><CardTitle>{formatINR(rows.reduce((a, r) => a + r.mrp_paise, 0))} at MRP on shelves</CardTitle><CardDescription>By shop and brand, largest first.</CardDescription></CardHeader>
          <CardContent>
            <table className="w-full text-sm">
              <thead className="text-left text-muted-foreground"><tr><th className="py-1">Shop</th><th>Brand</th><th>0–10 d</th><th>10–25 d</th><th>25–30 d</th><th>30+ d</th><th>MRP</th></tr></thead>
              <tbody>{rows.map((r) => (
                <tr key={r.shop + r.brand} className="border-t border-border"><td className="py-1.5">{r.shop}</td><td>{r.brand}</td><td>{r.d0_10}</td><td>{r.d10_25}</td>
                  <td className={r.d25_30 ? 'font-semibold text-warning' : ''}>{r.d25_30}</td><td>{r.d30_plus}</td><td>{formatINR(r.mrp_paise)}</td></tr>
              ))}</tbody>
            </table>
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
