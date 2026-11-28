/**
 * Prices and terms (PRD 17.3): QAPDA's offers on brand goods (seen before they start), and asking QAPDA for a better
 * refill margin or a lower online cut. QAPDA accepts, counters or rejects; accepted terms apply from then on.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, View } from 'react-native';
import { campaignOptin, myCampaigns, type ShopCampaign } from '@qapda/catalog';
import { askTerms, TERMS_LABEL, type Negotiation, type PriceRule } from '@qapda/orders';
import { loadSession, type ShopSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Choice, Field, Notice, P, Screen } from '../src/ui';

export default function Terms() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [rules, setRules] = useState<PriceRule[]>([]);
  const [camps, setCamps] = useState<Record<string, ShopCampaign>>({});
  const [negs, setNegs] = useState<Negotiation[]>([]);
  const [kind, setKind] = useState<Negotiation['kind']>('refill_margin');
  const [pct, setPct] = useState('');
  const [why, setWhy] = useState('');
  const [msg, setMsg] = useState<{ tone: 'danger' | 'success'; text: string } | null>(null);
  const load = useCallback(() => {
    void loadSession().then((x) => {
      setS(x);
      void supabase.schema('catalog').from('price_rules').select('*').is('stopped_at', null).order('starts_at').then(({ data }) => setRules(((data ?? []) as PriceRule[]).filter((r) => !r.ends_at || r.ends_at > new Date().toISOString())));
      if (x?.shop) void myCampaigns(rpc(), x.shop.org_id).then((cs) => setCamps(Object.fromEntries(cs.map((c) => [c.id, c])))).catch(() => setCamps({}));
      if (x?.shop) void supabase.schema('orders').from('negotiations').select('*').eq('org_id', x.shop.org_id).order('created_at', { ascending: false }).then(({ data }) => setNegs((data ?? []) as Negotiation[]));
    }).catch(() => setS(null));
  }, []);
  useFocusEffect(load);
  if (s === null) return <Redirect href="/login?next=/terms" />;
  if (s === undefined) return <Screen><Brand subtitle="Prices and terms" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/terms" />;
  if (!s.shop || s.shop.role !== 'franchisee_owner') return <Screen><Brand subtitle="Prices and terms" /><Card><P muted>For the shop owner.</P></Card></Screen>;
  const shop = s.shop;
  async function ask() {
    const bps = Math.round(Number(pct) * 100);
    if (!Number.isFinite(bps) || bps <= 0) { setMsg({ tone: 'danger', text: 'Enter the percentage you are asking for' }); return; }
    try { await askTerms(rpc(), shop.org_id, kind, bps, why); setMsg({ tone: 'success', text: 'Sent to QAPDA.' }); setPct(''); setWhy(''); load(); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' }); }
  }
  return (
    <Screen>
      <Brand subtitle="Prices and terms" />
      <Card title="QAPDA offers on brand goods">
        <P muted>QAPDA sets the selling price of brand goods in your shop and online. Online, an offer comes from QAPDA's cut; in your shop, the lower price comes from your margin. You cannot opt brand goods out.</P>
        {rules.length === 0 ? <P muted>No offers now.</P> : rules.map((r) => (
          <View key={r.id} style={{ gap: 4 }}>
            <P>{r.name}: <P bold>{r.discount_bps / 100}% off</P> {r.scope === 'all' ? 'all brand goods' : r.scope === 'category' ? `category ${r.scope_ref}` : 'one brand'} · from {new Date(r.starts_at).toLocaleDateString('en-IN', { dateStyle: 'medium' })}{r.ends_at ? ` to ${new Date(r.ends_at).toLocaleDateString('en-IN', { dateStyle: 'medium' })}` : ''}</P>
            <P muted size={13}>At your counter the brand-goods discount comes from your margin; online, QAPDA's cut pays for it. Brand goods cannot be opted out.</P>
            {camps[r.id]?.own_goods_allowed && s.shop?.role === 'franchisee_owner' && s.ownOn ? (
              <Button title={camps[r.id]!.own_goods_in ? 'My own products are in — take them out' : 'Put my own products in this offer too'} variant="outline"
                onPress={() => void campaignOptin(rpc(), s.shop!.org_id, r.id, !camps[r.id]!.own_goods_in).then(() => { setMsg({ tone: 'success', text: camps[r.id]!.own_goods_in ? 'Your own products are out of this offer.' : 'Your own products are in this offer.' }); load(); }).catch((e: Error) => setMsg({ tone: 'danger', text: e.message }))} />
            ) : null}
          </View>
        ))}
      </Card>
      {s.negotiationOn ? (
        <Card title="Ask QAPDA">
          <Choice label={TERMS_LABEL.refill_margin} detail="What you earn when you refill (MRP − your margin is what you pay)" selected={kind === 'refill_margin'} onPress={() => setKind('refill_margin')} />
          <Choice label={TERMS_LABEL.online_cut} detail="What QAPDA keeps from your online sales of brand goods" selected={kind === 'online_cut'} onPress={() => setKind('online_cut')} />
          <Field label="You ask for (%)" keyboardType="decimal-pad" value={pct} onChangeText={setPct} />
          <Field label="Why (optional)" value={why} onChangeText={setWhy} />
          <Button title="Send request" onPress={() => void ask()} />
          {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
        </Card>
      ) : null}
      {negs.map((n) => (
        <Card key={n.id}>
          <P bold>{TERMS_LABEL[n.kind]}: asked {n.asked_bps / 100}%{n.current_bps != null ? ` (was ${n.current_bps / 100}%)` : ''}</P>
          <P muted>{n.status === 'open' ? 'Waiting for QAPDA' : n.status === 'accepted' ? `Accepted — ${n.final_bps! / 100}% from ${new Date(n.created_at).toLocaleDateString('en-IN')}` : n.status === 'countered' ? `QAPDA offered ${n.final_bps! / 100}% — now applies` : 'Not accepted'}{n.note ? ` · ${n.note}` : ''}</P>
        </Card>
      ))}
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
