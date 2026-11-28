/**
 * My money with QAPDA (PRD 20.1, 20.4): what QAPDA owes the shop (UPI / card sales, refunds) or the shop owes (freight,
 * refills from balance), the fee still held, and weekly statements. A due is paid by UPI within 3 days, or recovered
 * from the fee and Refill stays blocked meanwhile.
 */
import { Redirect, router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator } from 'react-native';
import { formatINR, myBalance, payDue, STATEMENT_STATUS, type MyBalance, type Statement } from '@qapda/ledger';
import { mySummary } from '@qapda/engage';
import { payWithRazorpay, type FunctionsClient } from '@qapda/payments';
import { testPaymentDecision } from '@qapda/pos';
import { loadSession, type ShopSession } from '../src/session';
import { StatementDetails } from '../src/statement';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Notice, P, Screen } from '../src/ui';

export default function Money() {
  const [s, setS] = useState<ShopSession | null | undefined>(undefined);
  const [bal, setBal] = useState<MyBalance | null>(null);
  const [rows, setRows] = useState<Statement[] | null>(null);
  const [paying, setPaying] = useState<{ st: Statement; id: string; amount: number; test: boolean } | null>(null);
  const [msg, setMsg] = useState<{ tone: 'danger' | 'success'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const [summary, setSummary] = useState<string | null>(null);
  const load = useCallback(() => {
    void loadSession().then((x) => {
      setS(x);
      if (!x?.shop) return;
      myBalance(rpc(), x.shop.org_id).then(setBal).catch(() => setBal(null));
      if (x.shop.role === 'franchisee_owner') mySummary(rpc(), x.shop.org_id).then(setSummary).catch(() => setSummary(null));
      void supabase.schema('settle').from('statements').select('*').eq('org_id', x.shop.org_id).order('due_by', { ascending: false })
        .then(({ data }) => setRows((data ?? []) as Statement[]));
    }).catch(() => setS(null));
  }, []);
  useFocusEffect(load);

  if (s === null) return <Redirect href="/login?next=/money" />;
  if (s === undefined) return <Screen><Brand subtitle="My money" /><ActivityIndicator /></Screen>;
  if (s.state.needs_mfa && !s.state.has_mfa) return <Redirect href="/login?step=mfa&next=/money" />;
  if (!s.shop || s.shop.role !== 'franchisee_owner' || !s.settleOn) {
    return <Screen><Brand subtitle="My money" /><Card title="Not open"><P muted>Statements are not open for you yet.</P></Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} /></Screen>;
  }
  const fail = (e: unknown) => setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' });
  async function pay(st: Statement) {
    setBusy(true); setMsg(null);
    try { const p = await payDue(rpc(), st.id, 'upi'); setPaying({ st, id: p.id, amount: p.amount_paise, test: p.test_mode }); } catch (e) { fail(e); } finally { setBusy(false); }
  }
  async function decide(paid: boolean) {
    if (!paying) return;
    setBusy(true);
    try { await testPaymentDecision(rpc(), paying.id, paid); setPaying(null); setMsg(paid ? { tone: 'success', text: 'Paid. Thank you.' } : { tone: 'danger', text: 'The payment failed. Try again.' }); load(); }
    catch (e) { fail(e); } finally { setBusy(false); }
  }
  const b = bal?.balance_paise ?? 0;

  return (
    <Screen>
      <Brand subtitle="My money" />
      {summary ? <Card title="Today so far"><P size={14}>{summary}</P><P muted size={13}>This summary is sent to you on WhatsApp at 9 pm each day.</P></Card> : null}
      <Card title={b >= 0 ? `QAPDA owes you ${formatINR(b)}` : `You owe QAPDA ${formatINR(-b)}`} tone="accent">
        <P muted>{b >= 0 ? 'Paid to your bank in the weekly settlement.' : 'Pay it when the weekly statement asks, within 3 days.'} UPI and card sales in your shop come in here in full (QAPDA pays the gateway fee); cash sales stay with you.</P>
        <P>Franchisee fee held by QAPDA: <P bold>{formatINR(bal?.fee_held_paise ?? 0)}</P></P>
        {bal?.refill_blocked ? <Notice tone="danger">Refill is blocked until your overdue amount is paid.</Notice> : null}
      </Card>
      {paying ? (
        <Card title={`Pay ${formatINR(paying.amount)}`}>
          {paying.test ? (<>
            <Notice tone="warning">TEST PAYMENT GATEWAY — no real money.</Notice>
            <Button title="I have paid (test)" busy={busy} onPress={() => void decide(true)} />
            <Button title="Payment failed (test)" variant="outline" disabled={busy} onPress={() => void decide(false)} />
          </>) : <Button title={`Pay ${formatINR(paying.amount)} with Razorpay`} busy={busy} onPress={() => { setBusy(true);
              void payWithRazorpay(supabase as unknown as FunctionsClient, paying.id, 'Due to QAPDA').then((r) => { if (r.ok) { setPaying(null); setMsg({ tone: 'success', text: 'Paid. Thank you.' }); load(); } else setMsg({ tone: 'danger', text: r.message }); })
                .catch((e: Error) => setMsg({ tone: 'danger', text: e.message })).finally(() => setBusy(false)); }} />}
        </Card>
      ) : null}
      {msg ? <Notice tone={msg.tone}>{msg.text}</Notice> : null}
      <Card title="Weekly statements">
        {rows === null ? <P muted>Loading…</P> : rows.length === 0 ? <P muted>No statements yet.</P> : rows.map((x) => (
          <Card key={x.id}>
            <P bold>{x.direction === 'payout' ? `QAPDA pays you ${formatINR(x.amount_paise)}` : `You owe ${formatINR(x.amount_paise)}${x.due_by ? ` — pay by ${new Date(x.due_by).toLocaleDateString('en-IN', { dateStyle: 'medium' })}` : ''}`}</P>
            <P muted size={14}>{STATEMENT_STATUS[x.status]}{(x.status === 'recovered' || x.status === 'part_recovered') && x.recovered_paise != null ? ` · ${formatINR(x.recovered_paise)} taken from your fee` : ''}{x.reference && x.reference !== 'gateway' ? ` · ${x.reference}` : ''}</P>
            {x.direction === 'due' && x.status === 'open' ? <P muted size={13}>If you have sold online since, you pay only what you owe now.</P> : null}
            {x.direction === 'due' && x.status === 'open' && !paying ? <Button title="Pay by UPI" busy={busy} onPress={() => void pay(x)} /> : null}
            <StatementDetails id={x.id} />
          </Card>
        ))}
      </Card>
      <Button title="Home" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
