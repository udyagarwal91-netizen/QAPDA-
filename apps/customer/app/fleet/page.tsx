'use client';
/**
 * QAPDA rider (Fleet, PRD 6): orders waiting for a rider, nearest first; accept; at the shop scan each piece; at the door
 * enter the customer's 4-digit code; earnings. The installable Fleet app with live GPS tracking comes later.
 */
import { useCallback, useEffect, useState } from 'react';
import { deliver, km, returnPickup, riderAccept, riderEarnings, riderJobs, riderPickup, riderReturnJobs, TEST_LOCATION, type CustomerOrder, type Job, type ReturnJob } from '@qapda/b2c';
import { parseScan } from '@qapda/inventory-qr';
import { formatINR } from '@qapda/ledger';
import { myLoginState } from '@qapda/auth';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardHeader, CardTitle, Input, Notice } from '@qapda/ui';
import { Frame } from '../../lib/frame';
import { Scanner } from '../../lib/scanner';

export default function Fleet() {
  const [rider, setRider] = useState<string | null | undefined>(undefined);
  const [jobs, setJobs] = useState<Job[]>([]);
  const [mine, setMine] = useState<CustomerOrder[]>([]);
  const [earn, setEarn] = useState<{ balance_paise: number; deliveries: number } | null>(null);
  const [scans, setScans] = useState<Record<string, string[]>>({});
  const [code, setCode] = useState<Record<string, string>>({});
  const [door, setDoor] = useState<Record<string, string[]>>({});
  const [rjobs, setRjobs] = useState<ReturnJob[]>([]);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const c = () => rpc(browserSupabase());
  const load = useCallback((r: string) => {
    riderJobs(c(), r, TEST_LOCATION.lat, TEST_LOCATION.lng).then(setJobs).catch(() => setJobs([]));
    void browserSupabase().schema('b2c').from('orders').select('*, order_lines(*)').eq('rider_org', r).in('status', ['ready_for_pickup', 'out_for_delivery'])
      .then(({ data }) => setMine((data ?? []) as CustomerOrder[]));
    riderEarnings(c(), r).then(setEarn).catch(() => setEarn(null));
    riderReturnJobs(c(), r).then(setRjobs).catch(() => setRjobs([]));
  }, []);
  useEffect(() => {
    void (async () => {
      await c().schema('identity').rpc('accept_my_invitations');
      const s = await myLoginState(c());
      const r = s.memberships.find((m) => m.role === 'rider')?.org_id ?? null;
      setRider(r); if (r) load(r);
    })();
  }, [load]);
  const act = async (f: () => Promise<unknown>, ok: string) => { setMsg(null); try { await f(); setMsg({ tone: 'success', text: ok }); if (rider) load(rider); } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } };

  if (rider === undefined) return <Frame title="Rider"><p className="text-sm text-muted-foreground">Loading…</p></Frame>;
  if (rider === null) return <Frame title="Rider"><Notice>This screen is for QAPDA riders. Ask QAPDA to add your mobile number.</Notice></Frame>;
  return (
    <Frame title="Rider">
      <Card><CardContent className="pt-6 text-sm">Earned {formatINR(earn?.balance_paise ?? 0)} to be paid in the weekly settlement · {earn?.deliveries ?? 0} deliveries</CardContent></Card>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {mine.map((o) => (
        <Card key={o.id}>
          <CardHeader><CardTitle>{o.status === 'ready_for_pickup' ? 'Pick up' : 'Deliver'} · {o.order_lines.length} item(s)</CardTitle></CardHeader>
          <CardContent className="flex flex-col gap-3 text-sm">
            <p>To: {o.address}</p>
            {o.status === 'ready_for_pickup' ? (
              <>
                <p>At the shop, scan each piece in the parcel:</p>
                <Scanner label="Scan a piece" onScan={(t) => { const p = parseScan(t); if (p?.type === 'piece') setScans((s) => ({ ...s, [o.id]: [...new Set([...(s[o.id] ?? []), p.serial])] })); }} />
                <p>{(scans[o.id] ?? []).length} of {o.order_lines.filter((l) => l.sku_id).length} brand pieces scanned{o.order_lines.some((l) => !l.sku_id) ? ' (plus the shop\'s own products)' : ''}</p>
                <Button disabled={(scans[o.id] ?? []).length !== o.order_lines.filter((l) => l.sku_id).length} onClick={() => void act(() => riderPickup(c(), rider, o.id, scans[o.id] ?? []), 'Picked up. Go to the customer.')}>Picked up</Button>
              </>
            ) : (
              <div className="flex flex-col gap-2">
                {o.order_lines.map((l) => (
                  <label key={l.id} className="flex items-center gap-2"><input type="checkbox" checked={(door[o.id] ?? []).includes(l.id)}
                    onChange={() => setDoor((d) => ({ ...d, [o.id]: (d[o.id] ?? []).includes(l.id) ? (d[o.id] ?? []).filter((x) => x !== l.id) : [...(d[o.id] ?? []), l.id] }))} />
                    Try and Buy — customer handed back: {l.label}</label>
                ))}
                <div className="flex gap-2">
                <Input aria-label="Customer's 4-digit code" placeholder="Customer's code" inputMode="numeric" maxLength={4} value={code[o.id] ?? ''} onChange={(e) => setCode((x) => ({ ...x, [o.id]: e.target.value }))} />
                <Button onClick={() => void act(() => deliver(c(), o.id, code[o.id] ?? '', door[o.id] ?? []), 'Delivered. Thank you!')}>Delivered</Button>
                </div>
              </div>
            )}
          </CardContent>
        </Card>
      ))}
      {rjobs.length > 0 && (
        <Card>
          <CardHeader><CardTitle>Return pickups</CardTitle></CardHeader>
          <CardContent className="flex flex-col gap-3 text-sm">
            {rjobs.map((j) => (
              <div key={j.return} className="flex flex-col gap-2 rounded-md border border-border p-2">
                <span>From {j.address} → {j.shop} · {j.items} item(s) · earn {formatINR(j.earning_paise)}</span>
                <Scanner label={`Scan returned piece (${j.return.slice(0, 4)})`} onScan={(t) => { const p = parseScan(t); if (p?.type === 'piece') setScans((s) => ({ ...s, [j.return]: [...new Set([...(s[j.return] ?? []), p.serial])] })); }} />
                <Button size="sm" disabled={(scans[j.return] ?? []).length !== j.items} onClick={() => void act(() => returnPickup(c(), j.return, rider, scans[j.return] ?? []), 'Collected. Take it to the shop; the shop scans it in.')}>Collected from customer</Button>
              </div>
            ))}
          </CardContent>
        </Card>
      )}
      <Card>
        <CardHeader><CardTitle>{jobs.length ? `${jobs.length} order${jobs.length > 1 ? 's' : ''} waiting for a rider` : 'No orders waiting'}</CardTitle></CardHeader>
        <CardContent className="flex flex-col gap-2 text-sm">
          {jobs.map((j) => (
            <div key={j.order} className="flex items-center justify-between gap-2 rounded-md border border-border p-2">
              <span>{j.shop} · {km(j.shop_distance_m)} away · trip {km(j.trip_m)} · {j.items} item(s) · earn {formatINR(j.earning_paise)}</span>
              <Button size="sm" onClick={() => void act(() => riderAccept(c(), rider, j.order), 'Accepted. Go to the shop.')}>Accept</Button>
            </div>
          ))}
          <Button variant="ghost" onClick={() => load(rider)}>Refresh</Button>
        </CardContent>
      </Card>
    </Frame>
  );
}
