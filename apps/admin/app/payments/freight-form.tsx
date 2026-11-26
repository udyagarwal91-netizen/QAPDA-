'use client';
import { useState, type FormEvent } from 'react';
import { rpc } from '@qapda/auth-ui';
import { rupeesToPaise } from '@qapda/catalog';
import { formatINR } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';

/** Reverse freight charged to the shop for each return box it sends back to a brand (PRD 18.2: paid by the franchisee). */
export function FreightForm({ currentPaise }: { currentPaise: number }) {
  const [v, setV] = useState(String(currentPaise / 100));
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  async function save(ev: FormEvent) {
    ev.preventDefault();
    const p = rupeesToPaise(v);
    if (p === null) return setMsg({ tone: 'danger', text: 'Enter an amount in rupees, e.g. 80' });
    const { error } = await rpc(browserSupabase()).schema('config').rpc('set_setting', { setting_key: 'reverse_freight_per_box', setting_value: { paise: String(p) } });
    setMsg(error ? { tone: 'danger', text: error.message } : { tone: 'success', text: `Saved: ${formatINR(p)} per return box.` });
  }
  return (
    <Card>
      <CardHeader><CardTitle>Reverse freight</CardTitle><CardDescription>Charged to the shop's balance for each return box it sends to a brand. ₹0 = not charged.</CardDescription></CardHeader>
      <CardContent>
        <form onSubmit={save} className="flex flex-wrap items-end gap-3">
          <Field label="Per return box (₹)"><Input inputMode="decimal" value={v} onChange={(e) => setV(e.target.value)} /></Field>
          <Button type="submit">Save</Button>
          {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        </form>
      </CardContent>
    </Card>
  );
}
