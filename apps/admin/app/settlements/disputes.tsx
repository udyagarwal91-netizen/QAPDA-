'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { decideDispute } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';

export function DecideDispute({ id }: { id: string }) {
  const router = useRouter();
  const [text, setText] = useState('');
  const [err, setErr] = useState<string | null>(null);
  return (
    <div className="flex flex-col gap-2">
      <div className="flex gap-2">
        <Input aria-label="Decision" placeholder="Decision (from the scan log). Any correction is a separate reversing entry." value={text} onChange={(e) => setText(e.target.value)} />
        <Button disabled={text.trim().length < 5} onClick={() => void decideDispute(rpc(browserSupabase()), id, text).then(() => router.refresh()).catch((e: Error) => setErr(e.message))}>Decide</Button>
      </div>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}
