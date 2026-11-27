'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { decideOwnOnline, decideReturn } from '@qapda/b2c';
import { pauseOwnOnline, suggestOnlinePrice } from '@qapda/catalog';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';

/** Approve a customer's return (a pickup is arranged) or reject it with a reason the customer sees. */
export function DecideCustomerReturn({ id }: { id: string }) {
  const router = useRouter();
  const [note, setNote] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const go = (approve: boolean) => decideReturn(rpc(browserSupabase()), id, approve, note).then(() => router.refresh()).catch((e: Error) => setErr(e.message));
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button size="sm" onClick={() => void go(true)}>Approve — arrange pickup</Button>
      <Input aria-label="Reason to reject" placeholder="Reason (to reject)" value={note} onChange={(e) => setNote(e.target.value)} className="h-9 w-56" />
      <Button size="sm" variant="outline" disabled={!note.trim()} onClick={() => void go(false)}>Reject</Button>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}

/** Approve or reject a shop's own product for the customer app (catalogue quality; PRD 4.3, 19.4). */
export function DecideOwnListing({ id }: { id: string }) {
  const router = useRouter();
  const [note, setNote] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const go = (approve: boolean) => decideOwnOnline(rpc(browserSupabase()), id, approve, note).then(() => router.refresh()).catch((e: Error) => setErr(e.message));
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button size="sm" onClick={() => void go(true)}>Approve</Button>
      <Input aria-label="Reason to reject" placeholder="Reason (to reject)" value={note} onChange={(e) => setNote(e.target.value)} className="h-9 w-56" />
      <Button size="sm" variant="outline" disabled={!note.trim()} onClick={() => void go(false)}>Reject</Button>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}

/** Quality watch row actions (decision 0030): suggest an online price, pause or resume the listing. */
export function OwnQualityActions({ id, status }: { id: string; status: string }) {
  const router = useRouter();
  const [price, setPrice] = useState('');
  const [why, setWhy] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const done = () => { setErr(null); setPrice(''); setWhy(''); router.refresh(); };
  const fail = (e: Error) => setErr(e.message);
  return (
    <div className="flex flex-col gap-2">
      <div className="flex flex-wrap gap-2">
        <Input aria-label="Suggested online price (₹)" placeholder="Suggest price ₹" className="h-9 w-36" inputMode="numeric" value={price} onChange={(e) => setPrice(e.target.value.replace(/\D/g, ''))} />
        <Input aria-label="Reason" placeholder="Reason / note" className="h-9 w-56" value={why} onChange={(e) => setWhy(e.target.value)} />
        <Button size="sm" variant="outline" disabled={!price} onClick={() => void suggestOnlinePrice(rpc(browserSupabase()), id, Number(price) * 100, why).then(done).catch(fail)}>Suggest price</Button>
        {status === 'approved' && <Button size="sm" variant="outline" disabled={why.trim().length < 5} onClick={() => void pauseOwnOnline(rpc(browserSupabase()), id, true, why).then(done).catch(fail)}>Pause online</Button>}
        {status === 'paused' && <Button size="sm" variant="outline" onClick={() => void pauseOwnOnline(rpc(browserSupabase()), id, false, why).then(done).catch(fail)}>Resume online</Button>}
      </div>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}
