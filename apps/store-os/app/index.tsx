/** Home: where the shop owner is in joining QAPDA (register → KYC check → fee → ready) and his purchase limit. */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator } from 'react-native';
import { ROLE_LABEL } from '@qapda/auth';
import { formatINR } from '@qapda/ledger';
import { joinStep } from '@qapda/orders';
import { ALERT_DAY, RETURN_WINDOW_DAYS } from '@qapda/inventory-qr';
import { forgetSession, loadSession, type ShopSession } from '../src/session';
import { configured, supabase } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen } from '../src/ui';

const STEPS = ['Register your shop', 'QAPDA checks your KYC', 'Pay the franchisee fee', 'QAPDA confirms the payment', 'Start buying'];

export default function Home() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [err, setErr] = useState<string | null>(null);
  const [closing, setClosing] = useState(0);
  useFocusEffect(useCallback(() => {
    loadSession().then((x) => {
      setS(x);
      // Day-25 alert (PRD 19.5): brand pieces whose return window closes within 5 days.
      if (x?.stockOn && x.shop?.status === 'approved') {
        const from = new Date(Date.now() - RETURN_WINDOW_DAYS * 864e5).toISOString(), to = new Date(Date.now() - ALERT_DAY * 864e5).toISOString();
        void supabase.schema('inventory').from('pieces').select('serial', { count: 'exact', head: true }).eq('holder_org_id', x.shop.org_id)
          .eq('status', 'received').gt('received_at', from).lte('received_at', to).then(({ count }) => setClosing(count ?? 0));
      }
    }).catch((e: Error) => setErr(e.message));
  }, []));

  if (!configured) return <Screen><Brand /><Notice tone="warning">The app is not connected to QAPDA yet.</Notice></Screen>;
  if (s === null) return <Redirect href="/login" />;
  if (s === undefined) return <Screen><Brand />{err ? <Notice tone="danger">{err}</Notice> : <ActivityIndicator />}</Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa" />;
  if (!s.appOn) return <Screen><Brand /><Card title="Not open yet"><P muted>The QAPDA shop app is not switched on for you yet.</P></Card></Screen>;

  const step = joinStep(s.shop, s.fee);
  const index = ['register', 'kyc_review', 'pay_fee', 'fee_check', 'ready'].indexOf(step);
  const logout = async () => { await forgetSession(); await supabase.auth.signOut({ scope: 'local' }); router.replace('/login'); };

  return (
    <Screen>
      <Brand subtitle={s.shop?.org_name ?? 'Store'} />
      <P muted>+{s.phone.slice(0, 2)} {s.phone.slice(2)}{s.shop ? ` · ${ROLE_LABEL[s.shop.role]}` : ''}</P>
      {closing > 0 ? <Notice tone="warning">{closing === 1 ? '1 brand piece closes' : `${closing} brand pieces close`} for return within 5 days. Return or replace {closing === 1 ? 'it' : 'them'} now if not selling.</Notice> : null}
      {closing > 0 ? <Button title="See stock" variant="outline" onPress={() => router.push('/stock')} /> : null}
      {s.shop && s.shop.role !== 'franchisee_owner' ? (
        <Card title="Welcome">
          <P>You are part of {s.shop.org_name}.</P>
          {s.posOn && s.shop.role === 'cashier' && s.shop.status === 'approved' ? <Button title="Sell (POS)" onPress={() => router.push('/sell')} /> : null}
          {s.b2cOn && ['cashier', 'delivery_boy'].includes(s.shop.role) && s.shop.status === 'approved' ? <Button title="Online orders" variant="outline" onPress={() => router.push('/online')} /> : null}
          {s.posOn && s.shop.role === 'cashier' && s.shop.status === 'approved' ? <Button title="Today's sales" variant="outline" onPress={() => router.push('/sales')} /> : null}
          {s.stockOn && s.shop.role === 'cashier' && s.shop.status === 'approved' ? <Button title="Stock" variant="outline" onPress={() => router.push('/stock')} /> : null}
          {s.ownOn && s.shop.role === 'cashier' && s.shop.status === 'approved' ? <Button title="My products (stock)" variant="outline" onPress={() => router.push('/products')} /> : null}
          {s.receiveOn && s.shop.role === 'cashier' && s.shop.status === 'approved'
            ? <Button title="Receive goods (scan box)" variant="outline" onPress={() => router.push('/receive')} />
            : null}
        </Card>
      ) : step === 'ready' && s.fee ? (
        <Card title="Your purchase limit" tone="accent">
          <P size={32} bold>{formatINR(s.fee.limit_paise)}</P>
          <P muted>Goods at MRP you can hold, from all brands — twice your fee of {formatINR(s.fee.fee_paid_paise)}.</P>
          {s.cartOn ? (s.hasOrder
            ? <>
                {s.posOn ? <Button title="Sell (POS)" onPress={() => router.push('/sell')} /> : null}
                {s.b2cOn ? <Button title="Online orders" variant="outline" onPress={() => router.push('/online')} /> : null}
                {s.refillOn ? <Button title="Refill or upgrade order — buy more" variant="outline" onPress={() => router.push('/catalogue')} /> : null}
                {s.posOn ? <Button title="Today's sales" variant="outline" onPress={() => router.push('/sales')} /> : null}
                {s.stockOn ? <Button title="Stock" variant="outline" onPress={() => router.push('/stock')} /> : null}
                {s.returnsOn ? <Button title="Send goods back (replace / refund)" variant="outline" onPress={() => router.push('/returns')} /> : null}
                {s.settleOn ? <Button title="My money" variant="outline" onPress={() => router.push('/money')} /> : null}
                <Button title="Prices and terms" variant="outline" onPress={() => router.push('/terms')} />
                {s.ownOn ? <Button title="My products" variant="outline" onPress={() => router.push('/products')} /> : null}
                {s.receiveOn ? <Button title="Receive goods (scan box)" variant={s.posOn ? 'outline' : 'primary'} onPress={() => router.push('/receive')} /> : null}
                <Button title="My orders" variant={s.receiveOn ? 'outline' : 'primary'} onPress={() => router.push('/orders')} />
              </>
            : <Button title="Buy from brands — first order" onPress={() => router.push('/catalogue')} />)
            : <P muted>Buying from brands opens soon.</P>}
          <Button title="Upgrade my tier" variant="outline" onPress={() => router.push('/fee')} />
        </Card>
      ) : (
        <Card title="Joining QAPDA">
          {STEPS.map((label, i) => <P key={label} bold={i === index} muted={i > index}>{i < index ? '✓ ' : i === index ? '→ ' : '   '}{label}</P>)}
        </Card>
      )}
      {step === 'register' && <Button title="Register my shop" onPress={() => router.push('/register')} />}
      {step === 'kyc_review' && <Notice>QAPDA is checking your GST, PAN and documents. You will be able to pay the fee once approved.</Notice>}
      {step === 'pay_fee' && (
        <>
          {s.fee?.last_rejection ? <Notice tone="danger">Your last payment was not confirmed: {s.fee.last_rejection.note}</Notice> : null}
          {s.feeOn ? <Button title="Pay the franchisee fee" onPress={() => router.push('/fee')} /> : <Notice>Fee payment opens soon.</Notice>}
        </>
      )}
      {step === 'fee_check' && s.fee?.open_claim && (
        <Notice>QAPDA is checking your payment of {formatINR(s.fee.open_claim.amount_paise)} (UTR {s.fee.open_claim.utr}). This usually takes one working day.</Notice>
      )}
      <Button title="Log out" variant="ghost" onPress={() => void logout()} />
    </Screen>
  );
}
