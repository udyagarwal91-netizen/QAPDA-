'use client';
import { useState, type FormEvent } from 'react';
import { rpc } from '@qapda/auth-ui';
import { GATEWAY_LABEL, setGateway, type GatewaySetting } from '@qapda/pos';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';

export function GatewayForm({ current }: { current: GatewaySetting }) {
  const [mode, setMode] = useState<GatewaySetting['mode']>(current.mode);
  const [fee, setFee] = useState((current.fee_bps / 100).toString());
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  async function save(ev: FormEvent) {
    ev.preventDefault();
    const bps = Math.round(Number(fee) * 100);
    if (!Number.isFinite(bps) || bps < 0 || bps > 1000) return setMsg({ tone: 'danger', text: 'Fee must be between 0% and 10%' });
    try {
      await setGateway(rpc(browserSupabase()), { mode, fee_bps: bps });
      setMsg({ tone: 'success', text: `Saved: ${GATEWAY_LABEL[mode]}, fee ${(bps / 100).toFixed(2)}%.` });
    } catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <Card>
      <CardHeader>
        <CardTitle>Payment gateway</CardTitle>
        <CardDescription>Shop UPI and card payments go through the gateway into QAPDA’s account. “Razorpay (live)” needs the Razorpay account connected first. Every change is in the audit log.</CardDescription>
      </CardHeader>
      <CardContent>
        <form onSubmit={save} className="grid gap-4 sm:grid-cols-3">
          <Field label="Gateway">
            <select aria-label="Gateway" value={mode} onChange={(e) => setMode(e.target.value as GatewaySetting['mode'])}
              className="h-10 rounded-md border border-border bg-background px-3 text-sm">
              {(Object.keys(GATEWAY_LABEL) as Array<GatewaySetting['mode']>).map((m) => <option key={m} value={m}>{GATEWAY_LABEL[m]}</option>)}
            </select>
          </Field>
          <Field label="Gateway fee (%)"><Input inputMode="decimal" value={fee} onChange={(e) => setFee(e.target.value)} /></Field>
          <div className="flex items-end"><Button type="submit">Save</Button></div>
          {msg && <div className="sm:col-span-3"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
        </form>
      </CardContent>
    </Card>
  );
}
