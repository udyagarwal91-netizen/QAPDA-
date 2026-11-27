import { formatINR } from '@qapda/ledger';
import { B2C_SWITCH, type Acceptance, type OwnQuality } from '@qapda/b2c';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff } from '../../lib/shell';
import { AddRider, SettleOnline } from './add-rider';
import { DecideCustomerReturn, DecideOwnListing, OwnQualityActions } from './returns';

export const dynamic = 'force-dynamic';

export default async function Riders() {
  const s = await staffSession('/riders');
  if (!(await screenOn(B2C_SWITCH))) return <AdminShell s={s} active="/riders"><SwitchedOff name="Riders and online orders" /></AdminShell>;
  const sb = await serverSupabase();
  const [{ data: riders }, { data: orders }, { data: rets }, { data: own }, { data: acc }, { data: qual }] = await Promise.all([
    sb.schema('identity').from('organisations').select('id, name, created_at').eq('kind', 'rider').order('name'),
    sb.schema('b2c').from('orders').select('id, status, total_paise, delivery_by, rider_org, created_at, escalated_at, address').order('created_at', { ascending: false }).limit(200),
    sb.schema('b2c').from('returns').select('id, reason, refund_paise, created_at, line_ids, photos').eq('status', 'requested').order('created_at'),
    sb.schema('catalog').from('own_items').select('id, org_id, colour, size, price_paise, mrp_paise, products(name, hsn, gst_bps)').eq('online_status', 'requested'),
    sb.schema('b2c').rpc('acceptance', { days: 30 }),
    sb.schema('b2c').rpc('own_quality', { days: 90 }),
  ]);
  const quality = ((qual ?? []) as OwnQuality[]);
  const shops = ((acc ?? []) as Acceptance[]);
  const listings = (own ?? []) as unknown as Array<{ id: string; org_id: string; colour: string | null; size: string | null; price_paise: number; mrp_paise: number | null; products: { name: string; hsn: string; gst_bps: number } }>;
  const pending = (rets ?? []) as Array<{ id: string; reason: string; refund_paise: number; created_at: string; line_ids: string[]; photos: string[] }>;
  // Return photos are private: short-lived links (10 minutes) for QAPDA staff.
  const allPhotos = pending.flatMap((r) => r.photos);
  const { data: signed } = allPhotos.length ? await sb.storage.from('return-photos').createSignedUrls(allPhotos, 600) : { data: [] };
  const photoUrl = new Map(((signed ?? []) as Array<{ path: string | null; signedUrl: string }>).map((x) => [x.path ?? '', x.signedUrl]));
  const os = (orders ?? []) as Array<{ id: string; status: string; total_paise: number; delivery_by: string | null; rider_org: string | null; escalated_at: string | null; address: string; created_at: string }>;
  const stuck = os.filter((o) => o.status === 'placed' && o.escalated_at);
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
          <CardContent className="flex flex-col gap-3">
            {stuck.length > 0 && <div className="rounded-md border border-border p-3 text-sm"><p className="font-semibold">No shop has accepted ({stuck.length}) — call the shop or cancel for the customer</p>
              {stuck.map((o) => <p key={o.id}>{new Date(o.created_at).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' })} · {formatINR(o.total_paise)} · {o.address}</p>)}</div>}
            <SettleOnline />
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Order acceptance — last 30 days</CardTitle><CardDescription>Shops must accept within 5 minutes or the order moves to the next shop (PRD 19.6). Territory condition: at least 90%.</CardDescription></CardHeader>
          <CardContent>
            {shops.length === 0 ? <p className="text-sm text-muted-foreground">No orders offered yet.</p> : (
              <ul className="divide-y divide-border rounded-md border border-border text-sm">
                {shops.map((a) => <li key={a.shop_id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2">
                  <span>{a.shop} · offered {a.offered} · accepted {a.accepted} · timed out {a.timeout} · declined {a.declined}</span>
                  <Badge tone={(a.rate_pct ?? 0) >= 90 ? 'success' : 'danger'}>{a.rate_pct ?? 0}%</Badge></li>)}
              </ul>
            )}
          </CardContent>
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
          <CardHeader><CardTitle>Shop products sold online — quality watch</CardTitle><CardDescription>Last 90 days: orders, customer rating and complaints per product (PRD 19.4). Suggest a better online price (the shop decides) or pause a listing after serious complaints.</CardDescription></CardHeader>
          <CardContent className="flex flex-col gap-3">
            {quality.length === 0 ? <p className="text-sm text-muted-foreground">No shop products sold online yet.</p> : quality.map((q) => (
              <div key={q.own_item_id} className="flex flex-col gap-2 rounded-md border border-border p-3 text-sm">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span><b>{q.label}</b> · {q.shop} · {q.orders} order{q.orders === 1 ? '' : 's'} · rating {q.avg_rating ?? '—'} · complaints {q.complaints}</span>
                  <Badge tone={q.complaints > 0 ? 'danger' : 'success'}>{q.online_status === 'paused' ? 'Paused' : q.online_status === 'approved' ? 'Online' : q.online_status}</Badge>
                </div>
                {q.last_complaint && <span className="text-muted-foreground">Latest complaint: “{q.last_complaint}”</span>}
                <OwnQualityActions id={q.own_item_id} status={q.online_status} />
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
                {r.photos.length > 0 ? <div className="flex flex-wrap gap-2">{r.photos.map((p) => photoUrl.get(p) ? <a key={p} href={photoUrl.get(p)} target="_blank" rel="noreferrer"><img src={photoUrl.get(p)} alt="Return photo" className="h-24 w-24 rounded-md border border-border object-cover" /></a> : null)}</div>
                  : <span className="text-muted-foreground">No photo.</span>}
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
