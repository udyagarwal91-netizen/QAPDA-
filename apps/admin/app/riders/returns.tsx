'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { decideOwnOnline, decideReturn } from '@qapda/b2c';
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
