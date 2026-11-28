'use client';
import { useState } from 'react';
import { rpc } from '@qapda/auth-ui';
import { cancelSubOrder } from '@qapda/orders';
import { browserSupabase } from '@qapda/supabase';
import { Button } from '@qapda/ui';

export function CancelPart({ subId }: { subId: string }) {
  const [busy, setBusy] = useState(false);
  return (
    <Button size="sm" variant="ghost" disabled={busy} onClick={async () => {
      const reason = prompt('Cancel this brand’s part of the order? Its stock goes back to the brand.\n\nReason (the shop and brand see it):');
      if (!reason?.trim()) return;
      setBusy(true);
      try { await cancelSubOrder(rpc(browserSupabase()), subId, reason.trim()); window.location.reload(); }
      catch (e) { alert(e instanceof Error ? e.message : 'Something went wrong'); setBusy(false); }
    }}>Cancel</Button>
  );
}
