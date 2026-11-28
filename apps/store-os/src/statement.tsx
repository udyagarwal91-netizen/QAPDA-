/** One statement, line by line, with download and the 7-day dispute (PRD 20.5; decision 0039). */
import { useState } from 'react';
import { Platform, View } from 'react-native';
import { disputeStatement, formatINR, statementCsv, statementLines, type StatementDetail } from '@qapda/ledger';
import { rpc } from './supabase';
import { Button, Field, Notice, P } from './ui';

export function StatementDetails({ id }: { id: string }) {
  const [d, setD] = useState<StatementDetail | null>(null);
  const [open, setOpen] = useState(false);
  const [why, setWhy] = useState('');
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const load = () => statementLines(rpc(), id).then(setD).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }));
  const download = () => {
    if (!d || Platform.OS !== 'web') return;
    const url = URL.createObjectURL(new Blob([statementCsv(d)], { type: 'text/csv' }));
    const a = document.createElement('a'); a.href = url; a.download = `statement-${d.to.slice(0, 10)}.csv`; a.click();
    setTimeout(() => URL.revokeObjectURL(url), 10_000);
  };
  if (!open) return <Button title="See lines" variant="ghost" onPress={() => { setOpen(true); void load(); }} />;
  return (
    <View style={{ gap: 6 }}>
      {d ? d.lines.length === 0 ? <P muted size={13}>No new lines in this period.</P> : d.lines.map((l, i) => (
        <P key={i} size={13}>{new Date(l.at).toLocaleDateString('en-IN', { dateStyle: 'medium' })} · {l.note ?? l.kind}{l.piece ? ` · piece ${l.piece}` : ''} · <P bold size={13}>{l.paise >= 0 ? '+' : '−'}{formatINR(Math.abs(l.paise))}</P></P>
      )) : <P muted size={13}>Loading…</P>}
      {d && Platform.OS === 'web' ? <Button title="Download (CSV)" variant="outline" onPress={download} /> : null}
      <Field label="Something wrong? Dispute within 7 days" value={why} onChangeText={setWhy} placeholder="Which order or piece, and what is wrong" />
      <Button title="Dispute this statement" variant="outline" disabled={why.trim().length < 5}
        onPress={() => void disputeStatement(rpc(), id, why).then(() => { setMsg({ tone: 'success', text: 'Disputed. QAPDA will check the scan log and decide; the money is held until then.' }); setWhy(''); })
          .catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))} />
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
    </View>
  );
}
