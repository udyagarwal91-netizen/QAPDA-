'use client';
import { useRouter } from 'next/navigation';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { resolveOfflineProblem } from '@qapda/pos';
import { browserSupabase } from '@qapda/supabase';
import { Button, Input, Notice } from '@qapda/ui';

export function Resolve({ id }: { id: string }) {
  const router = useRouter();
  const [note, setNote] = useState('');
  const [err, setErr] = useState<string | null>(null);
  return (
    <div className="flex flex-col gap-2">
      <div className="flex gap-2">
        <Input aria-label="Decision" placeholder="What was decided" value={note} onChange={(e) => setNote(e.target.value)} />
        <Button disabled={note.trim().length < 3} onClick={() => void resolveOfflineProblem(rpc(browserSupabase()), id, note).then(() => router.refresh()).catch((e: Error) => setErr(e.message))}>Close</Button>
      </div>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}
