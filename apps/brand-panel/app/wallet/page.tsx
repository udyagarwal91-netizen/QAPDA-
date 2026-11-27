import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { ADS_SWITCH, AD_PLACE_LABEL, AI_LABEL, AI_SWITCH, WALLET_SWITCH, WHATSAPP_SWITCH, type AdCampaign, type AiAction, type Wallet } from '@qapda/engage';
import { formatINR } from '@qapda/ledger';
import { serverSupabase } from '@qapda/supabase/server';
import { Badge, Card, CardContent, CardDescription, CardHeader, CardTitle, Notice } from '@qapda/ui';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../lib/shell';
import { AiTool, Campaign, Recharge, Sponsor, StopAd } from './actions';

export const dynamic = 'force-dynamic';

export default async function WalletPage() {
  const ctx = await brandContext('/wallet');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'wallet')) redirect('/');
  if (!(await screenOn(WALLET_SWITCH))) return <BrandShell ctx={ctx} active="/wallet"><SwitchedOff name="Wallet" /></BrandShell>;
  const org = ctx.brand.org_id;
  const owner = ctx.brand.role === 'brand_owner';
  const sb = await serverSupabase();
  const [{ data: w }, { data: rch }, { data: jobs }, { data: camps }, { data: prods }, aiOn, waOn, adsOn, { data: ads }, { data: live }] = await Promise.all([
    sb.schema('engage').rpc('wallet', { org }),
    sb.schema('engage').from('recharges').select('id, amount_paise, status, created_at').eq('org_id', org).order('created_at', { ascending: false }).limit(20),
    sb.schema('engage').from('ai_jobs').select('id, product_id, action, cost_paise, status, created_at').eq('org_id', org).order('created_at', { ascending: false }).limit(20),
    sb.schema('engage').from('campaigns').select('id, audience, message, recipients, cost_paise, created_at').eq('org_id', org).order('created_at', { ascending: false }).limit(20),
    sb.schema('catalog').from('products').select('id, name, base_code').eq('org_id', org).order('name'),
    screenOn(AI_SWITCH), screenOn(WHATSAPP_SWITCH), screenOn(ADS_SWITCH),
    sb.schema('engage').from('ad_campaigns').select('*').eq('org_id', org).order('created_at', { ascending: false }).limit(20),
    sb.schema('catalog').from('products').select('id, name, base_code').eq('org_id', org).eq('status', 'live').order('name'),
  ]);
  const adList = (ads ?? []) as AdCampaign[];
  const liveProducts = (live ?? []) as Array<{ id: string; name: string; base_code: string }>;
  const wallet = w as Wallet | null;
  const products = (prods ?? []) as Array<{ id: string; name: string; base_code: string }>;
  const name = new Map(products.map((p) => [p.id, p.name]));
  return (
    <BrandShell ctx={ctx} active="/wallet">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Wallet</h1>
          <p className="mt-1 text-muted-foreground">Prepaid credits for AI listing and WhatsApp campaigns (PRD 14.4). The cost is shown before every action; failed AI actions are refunded.</p>
        </div>
        <Card>
          <CardHeader>
            <CardTitle>{formatINR(wallet?.balance_paise ?? 0)} in your wallet</CardTitle>
            <CardDescription>Recharge by UPI or card through QAPDA's payment gateway.</CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-3">
            {wallet?.low && <Notice tone="warning">Low balance — below {formatINR(wallet.rates.low_balance_paise)}. Recharge to keep using AI and WhatsApp.</Notice>}
            {owner || ctx.brand.role === 'accounts' ? <Recharge orgId={org} /> : <p className="text-sm text-muted-foreground">Only the brand owner or accounts can recharge.</p>}
          </CardContent>
        </Card>
        {aiOn && wallet && ['brand_owner', 'catalog_manager'].includes(ctx.brand.role) && (
          <Card>
            <CardHeader><CardTitle>AI listing</CardTitle>
              <CardDescription>Test mode: a built-in writer drafts titles and descriptions; image tools start when the AI model is connected (refunded until then).</CardDescription></CardHeader>
            <CardContent><AiTool orgId={org} products={products} wallet={wallet} /></CardContent>
          </Card>
        )}
        {waOn && wallet && owner && (
          <Card>
            <CardHeader><CardTitle>WhatsApp campaign</CardTitle>
              <CardDescription>Only QAPDA and brands can broadcast (PRD 7.2). Test mode: messages queue until the WhatsApp provider is connected.</CardDescription></CardHeader>
            <CardContent><Campaign orgId={org} rate={wallet.rates.whatsapp_message} /></CardContent>
          </Card>
        )}
        {adsOn && wallet && owner && (
          <Card>
            <CardHeader><CardTitle>Sponsored placement</CardTitle>
              <CardDescription>Show a product first in the customer app and / or in shops' Store OS catalogue (PRD 14.4). Charged per day from your wallet; views are counted for your report, never charged.</CardDescription></CardHeader>
            <CardContent className="flex flex-col gap-4">
              <Sponsor orgId={org} products={liveProducts} rate={wallet.rates.ad_day} wallet={wallet.balance_paise} />
              {adList.length > 0 && (
                <ul className="divide-y divide-border rounded-md border border-border text-sm">
                  {adList.map((a) => (
                    <li key={a.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2">
                      <span>{name.get(a.product_id) ?? 'Product'} · {AD_PLACE_LABEL[a.placement]} · {a.days} days at {formatINR(a.day_rate_paise)} · {a.impressions} views{a.note ? ` · ${a.note}` : ''}</span>
                      <span className="flex items-center gap-2"><Badge tone={a.status === 'active' ? 'success' : 'warning'}>{a.status}</Badge>{a.status === 'active' || a.status === 'paused' ? <StopAd id={a.id} /> : null}</span>
                    </li>
                  ))}
                </ul>
              )}
            </CardContent>
          </Card>
        )}
        <Card>
          <CardHeader><CardTitle>History</CardTitle></CardHeader>
          <CardContent>
            <ul className="divide-y divide-border rounded-md border border-border text-sm">
              {[...((rch ?? []) as Array<{ id: string; amount_paise: number; status: string; created_at: string }>).map((r) => ({ at: r.created_at, id: r.id,
                  text: `Recharge ${formatINR(r.amount_paise)}`, badge: r.status === 'paid' ? 'Credited' : r.status === 'cancelled' ? 'Cancelled' : 'Awaiting payment', ok: r.status === 'paid' })),
                ...((jobs ?? []) as Array<{ id: string; product_id: string; action: AiAction; cost_paise: number; status: string; created_at: string }>).map((j) => ({ at: j.created_at, id: j.id,
                  text: `${AI_LABEL[j.action]} · ${name.get(j.product_id) ?? ''} · −${formatINR(j.cost_paise)}`, badge: j.status === 'done' ? 'Done' : 'Refunded', ok: j.status === 'done' })),
                ...((camps ?? []) as Array<{ id: string; audience: string; recipients: number; cost_paise: number; created_at: string }>).map((c) => ({ at: c.created_at, id: c.id,
                  text: `WhatsApp to ${c.recipients} ${c.audience} · −${formatINR(c.cost_paise)}`, badge: 'Queued', ok: true })),
              ].sort((a, b) => b.at.localeCompare(a.at)).map((x) => (
                <li key={x.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2">
                  <span>{new Date(x.at).toLocaleDateString('en-IN', { dateStyle: 'medium' })} · {x.text}</span>
                  <Badge tone={x.ok ? 'success' : 'warning'}>{x.badge}</Badge>
                </li>
              ))}
            </ul>
          </CardContent>
        </Card>
      </div>
    </BrandShell>
  );
}
