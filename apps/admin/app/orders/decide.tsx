'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { decideDiscrepancy, OUTCOME_LABEL, type ProblemOutcome } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';

/** Decide a problem from the scan log: where do the pieces go? The reason is shown to both sides. */
export function DecideProblem({ id, hasPieces }: { id: string; hasPieces: boolean }) {
  const router = useRouter();
  const [outcome, setOutcome] = useState<ProblemOutcome>(hasPieces ? 'to_shop' : 'no_change');
  const [reason, setReason] = useState('');
  const [err, setErr] = useState<string | null>(null);
  const options = (Object.keys(OUTCOME_LABEL) as ProblemOutcome[]).filter((o) => hasPieces || o === 'no_change');
  async function go() {
    setErr(null);
    try { await decideDiscrepancy(rpc(browserSupabase()), id, outcome, reason); router.refresh(); }
    catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); }
  }
  return (
    <div className="mt-1 flex flex-wrap items-center gap-2">
      <select aria-label="Decision" value={outcome} onChange={(e) => setOutcome(e.target.value as ProblemOutcome)} className="h-9 rounded-md border border-border bg-background px-2 text-sm">
        {options.map((o) => <option key={o} value={o}>{OUTCOME_LABEL[o]}</option>)}
      </select>
      <Input aria-label="Reason" placeholder="Reason (both sides see it)" value={reason} onChange={(e) => setReason(e.target.value)} className="h-9 w-64" />
      <Button size="sm" disabled={!reason.trim()} onClick={() => void go()}>Decide</Button>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}
