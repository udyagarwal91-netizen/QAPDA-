import { ADMIN_SWITCHES } from '@qapda/catalog';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle } from '@qapda/ui';
import { AdminShell, screenOn, staffSession, SwitchedOff, when } from '../../lib/shell';

export const dynamic = 'force-dynamic';

interface Row { id: string; submitted_at: string; details: { authorised_person?: string; gstin?: string }; documents: string[];
  organisations: { name: string; kind: string } | null }

export default async function Approvals() {
  const s = await staffSession('/approvals');
  if (!(await screenOn(ADMIN_SWITCHES.approvals))) return <AdminShell s={s} active="/approvals"><SwitchedOff name="Approvals" /></AdminShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('identity').from('kyc_applications')
    .select('id, submitted_at, details, documents, organisations(name, kind)').eq('status', 'submitted').order('submitted_at');
  const rows = (data ?? []) as unknown as Row[];
  return (
    <AdminShell s={s} active="/approvals">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Approvals</h1>
          <p className="mt-1 text-muted-foreground">Brands and franchisees waiting for KYC approval, oldest first. QAPDA Admin or Ops can decide.</p>
        </div>
        <Card>
          <CardHeader>
            <CardTitle>{rows.length ? `${rows.length} waiting` : 'Nothing waiting'}</CardTitle>
            <CardDescription>Open an application to see its details and documents.</CardDescription>
          </CardHeader>
          {rows.length > 0 && (
            <CardContent>
              <ul className="divide-y divide-border rounded-md border border-border">
                {rows.map((r) => (
                  <li key={r.id}>
                    <a href={`/approvals/${r.id}`} className="flex flex-wrap items-center justify-between gap-2 px-3 py-3 text-sm hover:bg-muted">
                      <span className="flex items-center gap-2 font-medium">
                        {r.organisations?.name}
                        <Badge tone="info">{r.organisations?.kind === 'brand' ? 'Brand' : 'Franchisee'}</Badge>
                      </span>
                      <span className="text-muted-foreground">
                        {r.details.gstin} · {r.documents.length} document{r.documents.length === 1 ? '' : 's'} · submitted {when(r.submitted_at)}
                      </span>
                    </a>
                  </li>
                ))}
              </ul>
            </CardContent>
          )}
        </Card>
      </div>
    </AdminShell>
  );
}
