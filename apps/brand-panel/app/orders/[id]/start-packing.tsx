'use client';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { startPacking } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button, Notice } from '@qapda/ui';

export function StartPacking({ subId }: { subId: string }) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  return (
    <div className="flex flex-col gap-2">
      <div><Button disabled={busy} onClick={async () => {
        setBusy(true); setErr(null);
        try { await startPacking(rpc(browserSupabase()), subId); window.location.assign(`/orders/${subId}/pack`); }
        catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); setBusy(false); }
      }}>Start packing</Button></div>
      <p className="text-sm text-muted-foreground">Once packing starts, the shop can no longer cancel; only QAPDA can.</p>
      {err && <Notice tone="danger">{err}</Notice>}
    </div>
  );
}
