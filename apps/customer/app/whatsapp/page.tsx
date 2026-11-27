'use client';
/** WhatsApp test chat: the same answers the QAPDA WhatsApp number will give once the WhatsApp provider is connected (PRD 7). */
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { botReply } from '@qapda/engage';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';
import { Frame } from '../../lib/frame';
import { getSpot, testSpot, type Spot } from '../../lib/store';

interface Line { from: 'me' | 'bot'; text: string }

export default function WhatsApp() {
  const [lines, setLines] = useState<Line[]>([]);
  const [text, setText] = useState('');
  const [spot, setSpotState] = useState<Spot | null>(null);
  const [busy, setBusy] = useState(false);
  async function say(t: string, where: Spot | null = spot) {
    setBusy(true);
    setLines((l) => [...l, { from: 'me', text: t }]);
    try { const r = await botReply(rpc(browserSupabase()), t, where?.lat, where?.lng); setLines((l) => [...l, { from: 'bot', text: r }]); }
    catch (e) { setLines((l) => [...l, { from: 'bot', text: e instanceof Error ? e.message : 'Something went wrong' }]); }
    finally { setBusy(false); setText(''); }
  }
  function share() { const s = getSpot() ?? testSpot(); setSpotState(s); void say(`📍 ${s.label}`, s); }
  return (
    <Frame title="WhatsApp (test)">
      <Notice tone="warning">TEST CHAT — this shows what the QAPDA WhatsApp number will reply. It goes live when the WhatsApp provider is connected.</Notice>
      <div className="flex min-h-64 flex-col gap-2 rounded-md border border-border bg-muted/30 p-3">
        {lines.length === 0 && <p className="text-sm text-muted-foreground">Say “hi” to start.</p>}
        {lines.map((l, i) => (
          <p key={i} className={`max-w-[85%] whitespace-pre-wrap rounded-lg px-3 py-2 text-sm ${l.from === 'me' ? 'self-end bg-primary text-primary-foreground' : 'self-start bg-card border border-border'}`}>
            {l.text.split(/(https:\/\/\S+)/).map((p, j) => (p.startsWith('https://') ? <a key={j} href={p.replace('https://qapda-customer.vercel.app', '')} className="underline">{p}</a> : p))}
          </p>
        ))}
      </div>
      <div className="flex gap-2">
        <Input aria-label="Message" value={text} onChange={(e) => setText(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter' && text.trim()) void say(text.trim()); }} placeholder="Type a message" />
        <Button disabled={busy || !text.trim()} onClick={() => void say(text.trim())}>Send</Button>
      </div>
      <Button variant="outline" disabled={busy} onClick={share}>Share location</Button>
    </Frame>
  );
}
