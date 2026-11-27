import { formatINR } from '@qapda/ledger';
import { B2C_SWITCH } from '@qapda/b2c';
import { serverSupabase } from '@qapda/supabase/server';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff } from '../../lib/shell';
import { AddRider, SettleOnline } from './add-rider';
import { DecideCustomerReturn, DecideOwnListing } from './returns';

export const dynamic = 'force-dynamic';

export default async function Riders() {
  const s = await staffSession('/riders');
  if (!(await screenOn(B2C_SWITCH))) return <AdminShell s={s} active="/riders"><SwitchedOff name="Riders and online orders" /></AdminShell>;
  const sb = await serverSupabase();
  const [{ data: riders }, { data: orders }, { data: rets }, { data: own }] = await Promise.all([
    sb.schema('identity').from('organisations').select('id, name, created_at').eq('kind', 'rider').order('name'),
    sb.schema('b2c').from('orders').select('id, status, total_paise, delivery_by, rider_org, created_at').order('created_at', { ascending: false }).limit(200),
    sb.schema('b2c').from('returns').select('id, reason, refund_paise, created_at, line_ids').eq('status', 'requested').order('created_at'),
    sb.schema('catalog').from('own_items').select('id, org_id, colour, size, price_paise, mrp_paise, products(name, hsn, gst_bps)').eq('online_status', 'requested'),
  ]);
  const listings = (own ?? []) as unknown as Array<{ id: string; org_id: string; colour: string | null; size: string | null; price_paise: number; mrp_paise: number | null; products: { name: string; hsn: string; gst_bps: number } }>;
  const pending = (rets ?? []) as Array<{ id: string; reason: string; refund_paise: number; created_at: string; line_ids: string[] }>;
  const os = (orders ?? []) as Array<{ id: string; status: string; total_paise: number; delivery_by: string | null; rider_org: string | null }>;
  const count = (st: string[]) => os.filter((o) => st.includes(o.status)).length;
  return (
    <AdminShell s={s} active="/riders">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Riders and online orders</h1>
          <p className="mt-1 text-muted-foreground">QAPDA riders deliver for shops that call one. Riders log in on the customer app at /fleet with their mobile number. Online orders settle 12 hours after delivery (runs every hour on its own).</p>
        </div>
        <Card>
          <CardHeader><CardTitle>Online orders</CardTitle>
            <CardDescription>Waiting for shops {count(['placed', 'accepted', 'packed'])} · Waiting for riders {count(['ready_for_pickup'])} · On the way {count(['out_for_delivery'])} · Delivered, settling {count(['delivered'])} · Settled {count(['completed'])} · Cancelled {count(['cancelled'])} · Value {formatINR(os.filter((o) => o.status !== 'cancelled').reduce((a, o) => a + o.total_paise, 0))}</CardDescription>
          </CardHeader>
          <CardContent><SettleOnline /></CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Shop products to approve for online ({listings.length})</CardTitle><CardDescription>Shops sell up to 25 of their own products online; check name, price and tax before approving.</CardDescription></CardHeader>
          <CardContent className="flex flex-col gap-3">
            {listings.length === 0 ? <p className="text-sm text-muted-foreground">None waiting.</p> : listings.map((i) => (
              <div key={i.id} className="flex flex-col gap-2 rounded-md border border-border p-3 text-sm">
                <span>{[i.products.name, i.colour, i.size].filter(Boolean).join(' · ')} · {formatINR(i.price_paise)}{i.mrp_paise ? ` (MRP ${formatINR(i.mrp_paise)})` : ''} · HSN {i.products.hsn} · GST {i.products.gst_bps / 100}%</span>
                <DecideOwnListing id={i.id} />
              </div>
            ))}
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Customer returns to decide ({pending.length})</CardTitle><CardDescription>Within 12 hours of delivery (PRD 13.2). Approving sends the shop's boy or a QAPDA rider to collect; the customer is refunded when the shop scans it back in.</CardDescription></CardHeader>
          <CardContent className="flex flex-col gap-3">
            {pending.length === 0 ? <p className="text-sm text-muted-foreground">None waiting.</p> : pending.map((r) => (
              <div key={r.id} className="flex flex-col gap-2 rounded-md border border-border p-3 text-sm">
                <span>{r.line_ids.length} item(s) · refund {formatINR(r.refund_paise)} · “{r.reason}”</span>
                <DecideCustomerReturn id={r.id} />
              </div>
            ))}
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Riders</CardTitle></CardHeader>
          <CardContent className="flex flex-col gap-4">
            <AddRider />
            <ul className="divide-y divide-border rounded-md border border-border text-sm">
              {((riders ?? []) as Array<{ id: string; name: string }>).map((r) => (
                <li key={r.id} className="px-3 py-2">{r.name} · {os.filter((o) => o.rider_org === r.id && ['delivered', 'completed'].includes(o.status)).length} deliveries</li>
              ))}
            </ul>
          </CardContent>
        </Card>
      </div>
    </AdminShell>
  );
}
