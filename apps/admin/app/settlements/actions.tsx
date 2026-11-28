'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { approvePayout, formatINR, markPaid, startPayout, recoverDue, runDay30, runWeek, voidStatement } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';

function useAct() {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const act = async (f: () => Promise<string>) => {
    setBusy(true); setMsg(null);
    try { setMsg({ tone: 'success', text: await f() }); router.refresh(); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); } finally { setBusy(false); }
  };
  return { busy, msg, act };
}

export function RunButtons() {
  const { busy, msg, act } = useAct();
  const c = () => rpc(browserSupabase());
  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap gap-2">
        <Button variant="outline" disabled={busy} onClick={() => void act(async () => { const r = await runDay30(c()); return `Day-30 close: ${r.pieces} piece(s), brands owed ${formatINR(r.brand_paise)}.`; })}>Run day-30 close now</Button>
        <Button disabled={busy} onClick={() => { if (window.confirm('Make this week\'s statements from balances up to now?')) void act(async () => { await runWeek(c()); return 'Statements made.'; }); }}>Run weekly settlement</Button>
      </div>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

export function PayoutAction({ id, approved, processing }: { id: string; approved: boolean; processing: boolean }) {
  const { busy, msg, act } = useAct();
  const [ref, setRef] = useState('');
  return (
    <div className="flex flex-wrap items-center gap-2">
      {processing ? (<>
        <span className="text-xs text-muted-foreground">Started — make the bank transfer, then record it</span>
        <Input aria-label="Bank reference (UTR)" placeholder="Bank reference (UTR)" value={ref} onChange={(e) => setRef(e.target.value)} className="h-9 w-48" />
        <Button size="sm" disabled={busy || !ref.trim()} onClick={() => void act(async () => { await markPaid(rpc(browserSupabase()), id, ref); return 'Recorded as paid.'; })}>Mark paid</Button>
      </>) : (<>
        <Button size="sm" disabled={busy} onClick={() => void act(async () => { await startPayout(rpc(browserSupabase()), id); return 'Started. Make the bank transfer now, then record its reference.'; })}>Start payout</Button>
        {approved ? <span className="text-xs text-muted-foreground">Approved — another staff member pays</span>
          : <Button size="sm" variant="outline" disabled={busy} onClick={() => void act(async () => { await approvePayout(rpc(browserSupabase()), id); return 'Approved. A different staff member now starts and records the payment.'; })}>Approve (large payout)</Button>}
      </>)}
      <VoidButton id={id} busy={busy} act={act} started={processing} />
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

export function RecoverAction({ id }: { id: string }) {
  const { busy, msg, act } = useAct();
  return (
    <div className="flex items-center gap-2">
      <Button size="sm" variant="outline" disabled={busy} onClick={() => void act(async () => `Recovered ${formatINR(await recoverDue(rpc(browserSupabase()), id))} from the fee.`)}>Recover from fee</Button>
      <VoidButton id={id} busy={busy} act={act} />
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
    </div>
  );
}

/** Cancel an open statement that is out of date; the next weekly run counts the balance afresh (money review B2). */
function VoidButton({ id, busy, act, started = false }: { id: string; busy: boolean; act: (f: () => Promise<string>) => Promise<void>; started?: boolean }) {
  return <Button size="sm" variant="ghost" disabled={busy} onClick={() => {
    // A started payout may already have been transferred: cancelling it would leave money out of the books (review note 7).
    if (started && !window.confirm('This payout was started. Cancel it ONLY if the bank transfer did NOT happen. Did the transfer NOT happen?')) return;
    const why = window.prompt('Why cancel this statement? (it is counted again in the next weekly run)');
    if (why && why.trim().length >= 3) void act(async () => { await voidStatement(rpc(browserSupabase()), id, why.trim()); return 'Statement cancelled.'; });
  }}>Cancel statement</Button>;
}
