'use client';
import { useState } from 'react';
import { decideKyc, KYC_LINK_SECONDS, logKycDocumentView } from '@qapda/auth';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';

export function DocumentButton({ orgId, path }: { orgId: string; path: string }) {
  const [err, setErr] = useState<string | null>(null);
  const name = path.split('/').pop()?.replace(/^\d+-/, '') ?? path;
  async function open() {
    setErr(null);
    const win = window.open('', '_blank');
    try {
      const sb = browserSupabase();
      await logKycDocumentView(rpc(sb), orgId, path);
      const { data, error } = await sb.storage.from('kyc-documents').createSignedUrl(path, KYC_LINK_SECONDS);
      if (error || !data) throw new Error(error?.message ?? 'Could not open the document');
      if (win) win.location.href = data.signedUrl; else window.location.href = data.signedUrl;
    } catch (e) {
      win?.close();
      setErr(e instanceof Error ? e.message : 'Could not open the document');
    }
  }
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button variant="outline" size="sm" onClick={open}>View {name}</Button>
      {err && <span className="text-sm text-danger">{err}</span>}
    </div>
  );
}

export function Decide({ applicationId }: { applicationId: string }) {
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  async function decide(decision: 'approved' | 'rejected') {
    if (decision === 'rejected' && !note.trim()) return setMsg({ tone: 'danger', text: 'Write what the applicant must fix before rejecting.' });
    setBusy(true); setMsg(null);
    try {
      await decideKyc(rpc(browserSupabase()), applicationId, decision, note.trim());
      window.location.assign('/approvals?done=' + decision);
    } catch (e) {
      setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong.' });
      setBusy(false);
    }
  }
  return (
    <Card>
      <CardHeader>
        <CardTitle>Decision</CardTitle>
        <CardDescription>Approving lets them trade. Rejecting sends your note to them; they fix it and submit again.</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-4">
        <Field label="Note" hint="Required to reject. The applicant sees it."><Input value={note} onChange={(e) => setNote(e.target.value)} /></Field>
        {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
        <div className="flex flex-wrap gap-2">
          <Button disabled={busy} onClick={() => decide('approved')}>Approve</Button>
          <Button variant="danger" disabled={busy} onClick={() => decide('rejected')}>Reject</Button>
        </div>
      </CardContent>
    </Card>
  );
}
