import { notFound } from 'next/navigation';
import { ADMIN_SWITCHES } from '@qapda/catalog';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../../lib/shell';
import { Decide, DocumentButton } from './decide';

export const dynamic = 'force-dynamic';

const LABELS: Record<string, string> = {
  gstin: 'GST number', pan: 'PAN', legal_name: 'Legal name', authorised_person: 'Authorised person',
  authorised_id_type: 'Their ID', email: 'Email', phone: 'Phone', address: 'Address',
};

interface App { id: string; org_id: string; submitted_at: string; status: string; note: string | null; decided_at: string | null;
  details: Record<string, unknown>; documents: string[] }

export default async function Application({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  const s = await staffSession(`/approvals/${id}`);
  if (!(await screenOn(ADMIN_SWITCHES.approvals))) return <AdminShell s={s} active="/approvals"><SwitchedOff name="Approvals" /></AdminShell>;
  const sb = await serverSupabase();
  const { data: app } = await sb.schema('identity').from('kyc_applications').select('*').eq('id', id).maybeSingle<App>();
  if (!app) notFound();
  const [{ data: org }, { data: history }] = await Promise.all([
    sb.schema('identity').from('organisations').select('name, kind, status').eq('id', app.org_id).maybeSingle<{ name: string; kind: string; status: string }>(),
    sb.schema('identity').from('kyc_applications').select('id, submitted_at, status, note, decided_at').eq('org_id', app.org_id).neq('id', id).order('submitted_at', { ascending: false }),
  ]);
  return (
    <AdminShell s={s} active="/approvals">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <a href="/approvals" className="text-sm text-muted-foreground hover:underline">← Approvals</a>
          <h1 className="mt-1 flex flex-wrap items-center gap-2 text-2xl font-semibold">
            {org?.name} <Badge tone="info">{org?.kind === 'brand' ? 'Brand' : 'Franchisee'}</Badge>
          </h1>
          <p className="mt-1 text-muted-foreground">Submitted {when(app.submitted_at)} · organisation status: {org?.status}</p>
        </div>
        <Card>
          <CardHeader><CardTitle>Details</CardTitle></CardHeader>
          <CardContent>
            <dl className="grid gap-x-6 gap-y-2 text-sm sm:grid-cols-[12rem_1fr]">
              {Object.entries(app.details).filter(([k, v]) => k !== 'documents' && v !== '' && v != null).map(([k, v]) => (
                <div key={k} className="contents">
                  <dt className="text-muted-foreground">{LABELS[k] ?? k}</dt>
                  <dd className="font-medium break-words">{String(v)}</dd>
                </div>
              ))}
            </dl>
            <p className="mt-3 text-xs text-muted-foreground">GST and PAN formats were checked on entry. Automatic look-up comes when a verification provider is chosen — check the documents by hand.</p>
          </CardContent>
        </Card>
        <Card>
          <CardHeader><CardTitle>Documents</CardTitle></CardHeader>
          <CardContent className="flex flex-col gap-2">
            {app.documents.length === 0 && <p className="text-sm text-muted-foreground">No documents uploaded.</p>}
            {app.documents.map((path) => <DocumentButton key={path} orgId={app.org_id} path={path} />)}
            <p className="text-xs text-muted-foreground">Each link works for 5 minutes. Every view is written to the audit log.</p>
          </CardContent>
        </Card>
        {app.status === 'submitted' ? <Decide applicationId={app.id} /> : (
          <Card><CardHeader><CardTitle>Already {app.status}</CardTitle></CardHeader>
            <CardContent className="text-sm">{when(app.decided_at)}{app.note ? ` — ${app.note}` : ''}</CardContent></Card>
        )}
        {(history ?? []).length > 0 && (
          <Card>
            <CardHeader><CardTitle>Earlier applications</CardTitle></CardHeader>
            <CardContent>
              <ul className="space-y-1 text-sm">
                {(history as Array<{ id: string; submitted_at: string; status: string; note: string | null }>).map((h) => (
                  <li key={h.id}>{when(h.submitted_at)} · <strong>{h.status}</strong>{h.note ? ` — ${h.note}` : ''}</li>
                ))}
              </ul>
            </CardContent>
          </Card>
        )}
      </div>
    </AdminShell>
  );
}
