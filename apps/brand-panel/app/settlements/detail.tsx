'use client';
/** One statement line by line, download, and the 7-day dispute (PRD 20.5; decision 0039). */
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { disputeStatement, formatINR, statementCsv, statementLines, type StatementDetail } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';

export function StatementDetails({ id }: { id: string }) {
  const [d, setD] = useState<StatementDetail | null>(null);
  const [open, setOpen] = useState(false);
  const [why, setWhy] = useState('');
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const c = () => rpc(browserSupabase());
  if (!open) return <Button size="sm" variant="ghost" onClick={() => { setOpen(true); void statementLines(c(), id).then(setD).catch((e: Error) => setMsg({ tone: 'danger', text: e.message })); }}>See lines</Button>;
  const download = () => {
    if (!d) return;
    const url = URL.createObjectURL(new Blob([statementCsv(d)], { type: 'text/csv' }));
    const a = document.createElement('a'); a.href = url; a.download = `statement-${d.to.slice(0, 10)}.csv`; a.click();
    setTimeout(() => URL.revokeObjectURL(url), 10_000);
  };
  return (
    <div className="flex w-full flex-col gap-2 rounded-md border border-border p-2 text-xs">
      {d ? (d.lines.length === 0 ? <p className="text-muted-foreground">No new lines in this period.</p> : (
        <table className="w-full"><tbody>{d.lines.map((l, i) => (
          <tr key={i} className="border-t border-border"><td className="py-1 pr-2">{new Date(l.at).toLocaleDateString('en-IN', { dateStyle: 'medium' })}</td>
            <td className="pr-2">{l.note ?? l.kind}{l.piece ? ` · piece ${l.piece}` : ''}</td><td className="text-right">{l.paise >= 0 ? '+' : '−'}{formatINR(Math.abs(l.paise))}</td></tr>
        ))}</tbody></table>)) : <p className="text-muted-foreground">Loading…</p>}
      {d && <div><Button size="sm" variant="outline" onClick={download}>Download CSV</Button></div>}
      <div className="flex flex-wrap gap-2">
        <Input aria-label="What is wrong" placeholder="Something wrong? Dispute within 7 days (order or piece)" value={why} onChange={(e) => setWhy(e.target.value)} className="h-8 min-w-64 flex-1" />
        <Button size="sm" variant="outline" disabled={why.trim().length < 5} onClick={() => void disputeStatement(c(), id, why)
          .then(() => { setMsg({ tone: 'success', text: 'Disputed. QAPDA will decide from the scan log; the money is held until then.' }); setWhy(''); })
          .catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))}>Dispute</Button>
      </div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}
