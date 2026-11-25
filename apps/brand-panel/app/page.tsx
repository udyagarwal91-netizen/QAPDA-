import { ROLE_LABEL } from '@qapda/auth';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Notice } from '@qapda/ui';
import { BrandShell, brandContext } from '../lib/shell';

export const dynamic = 'force-dynamic';

const STATUS: Record<string, { label: string; tone: 'success' | 'warning' | 'danger' | 'neutral' }> = {
  approved: { label: 'Approved', tone: 'success' },
  pending: { label: 'Waiting for QAPDA approval', tone: 'warning' },
  suspended: { label: 'Suspended', tone: 'danger' },
  exited: { label: 'Exited', tone: 'neutral' },
};

export default async function Home() {
  const ctx = await brandContext('/');
  const brand = ctx.brand;
  type Latest = { status: string; note: string | null };
  let latest: Latest | null = null;
  if (brand && brand.status === 'pending') {
    const sb = await serverSupabase();
    const { data } = await sb.schema('identity').from('kyc_applications').select('status, note')
      .eq('org_id', brand.org_id).order('submitted_at', { ascending: false }).limit(1);
    latest = (data?.[0] as Latest | undefined) ?? null;
  }
  return (
    <BrandShell ctx={ctx} active="/">
      <div className="flex flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">{brand ? brand.org_name : 'Welcome to QAPDA'}</h1>
          <p className="mt-1 text-muted-foreground">
            {brand ? `You are logged in as ${ROLE_LABEL[brand.role]}.` : 'Register your brand to start listing products with QAPDA.'}
          </p>
        </div>
        {!brand && (
          <Card>
            <CardHeader>
              <CardTitle>Register your brand</CardTitle>
              <CardDescription>GST, PAN, authorised person and KYC documents. QAPDA reviews and approves.</CardDescription>
            </CardHeader>
            <CardContent><Button asChild><a href="/register">Start registration</a></Button></CardContent>
          </Card>
        )}
        {brand && (
          <Card>
            <CardHeader>
              <div className="flex flex-wrap items-center justify-between gap-3">
                <CardTitle>Brand status</CardTitle>
                <Badge tone={STATUS[brand.status]?.tone ?? 'neutral'}>{STATUS[brand.status]?.label ?? brand.status}</Badge>
              </div>
              <CardDescription>
                {brand.status === 'approved' && 'Your brand can list products, receive orders and get paid.'}
                {brand.status === 'pending' && 'QAPDA is checking your KYC. Until then you can set up your team, but not list products or receive money.'}
                {brand.status === 'suspended' && 'You can see your data but cannot change anything. Contact QAPDA.'}
              </CardDescription>
            </CardHeader>
            {latest?.status === 'rejected' && (
              <CardContent><Notice tone="danger">QAPDA asked for changes: {latest.note}</Notice></CardContent>
            )}
          </Card>
        )}
      </div>
    </BrandShell>
  );
}
