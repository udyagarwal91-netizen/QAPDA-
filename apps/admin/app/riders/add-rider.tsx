'use client';
import { useRouter } from 'next/navigation';
import { useState, type FormEvent } from 'react';
import { addRider, settleDue } from '@qapda/b2c';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Field, Input, Notice } from '@qapda/ui';

export function AddRider() {
  const router = useRouter();
  const [name, setName] = useState(''); const [phone, setPhone] = useState('');
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  async function add(ev: FormEvent) {
    ev.preventDefault();
    try { await addRider(rpc(browserSupabase()), name, phone); setMsg({ tone: 'success', text: `${name} added. They log in at /fleet with ${phone}.` }); setName(''); setPhone(''); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <form onSubmit={add} className="flex flex-wrap items-end gap-3">
      <Field label="Rider's name"><Input value={name} onChange={(e) => setName(e.target.value)} /></Field>
      <Field label="Mobile number"><Input inputMode="numeric" value={phone} onChange={(e) => setPhone(e.target.value)} /></Field>
      <Button type="submit">Add rider</Button>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </form>
  );
}

export function SettleOnline() {
  const router = useRouter();
  const [msg, setMsg] = useState<string | null>(null);
  return (
    <div className="flex flex-wrap items-center gap-3">
      <Button variant="outline" onClick={() => void settleDue(rpc(browserSupabase())).then((n) => { setMsg(`${n} order(s) settled.`); router.refresh(); }).catch((e: Error) => setMsg(e.message))}>Settle delivered orders now</Button>
      {msg && <span className="text-sm">{msg}</span>}
    </div>
  );
}
