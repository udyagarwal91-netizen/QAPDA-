/** Pay the franchisee fee by bank transfer (decision 0009): choose a tier, pay QAPDA, enter the bank reference. */
import * as Clipboard from 'expo-clipboard';
import { router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { View } from 'react-native';
import { formatINR } from '@qapda/ledger';
import { claimFeePayment, feeDue, limitAfter, normaliseUtr, type BankAccount, type FeeTier } from '@qapda/orders';
import { loadSession, type ShopSession } from '../src/session';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Choice, Field, Notice, P, Screen } from '../src/ui';

const today = () => new Date(Date.now() + 5.5 * 3600_000).toISOString().slice(0, 10);

export default function Fee() {
  const [s, setS] = useState<ShopSession | null>(null);
  const [tiers, setTiers] = useState<FeeTier[]>([]);
  const [bank, setBank] = useState<BankAccount | null>(null);
  const [tier, setTier] = useState<string | null>(null);
  const [utr, setUtr] = useState('');
  const [paidOn, setPaidOn] = useState(today());
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  useFocusEffect(useCallback(() => {
    void (async () => {
      setS(await loadSession());
      const [{ data: t }, { data: b }] = await Promise.all([
        supabase.schema('franchise').from('fee_tiers').select('id, fee_paise, limit_paise, retired_at').is('retired_at', null).order('fee_paise'),
        supabase.schema('config').from('settings').select('value').eq('key', 'qapda_bank_account').maybeSingle<{ value: BankAccount }>(),
      ]);
      setTiers((t ?? []) as FeeTier[]); setBank(b?.value ?? null);
    })();
  }, []));

  const paid = s?.fee?.fee_paid_paise ?? 0;
  const chosen = tiers.find((t) => t.id === tier);
  const due = chosen ? feeDue(chosen.fee_paise, paid) : null;

  async function submit() {
    setErr(null);
    if (!s?.shop || !chosen || !due) return setErr('Choose a tier');
    const u = normaliseUtr(utr);
    if (!u.ok) return setErr(u.message);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(paidOn)) return setErr('Enter the payment date as YYYY-MM-DD');
    setBusy(true);
    try { await claimFeePayment(rpc(), s.shop.org_id, chosen.id, u.value, paidOn); router.replace('/'); }
    catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle={paid ? 'Upgrade your tier' : 'Franchisee fee'} />
      <Card title="1. Choose your tier">
        <P muted>Your fee buys goods worth twice the fee at MRP, from all brands. {paid ? `You have paid ${formatINR(paid)}; an upgrade pays only the difference.` : ''}</P>
        {tiers.filter((t) => t.fee_paise > paid).map((t) => (
          <Choice key={t.id} selected={tier === t.id} onPress={() => setTier(t.id)}
            label={`${formatINR(t.fee_paise)} fee`} detail={`Goods worth ${formatINR(limitAfter(t.fee_paise))} at MRP${paid ? ` · pay ${formatINR(t.fee_paise - paid)}` : ''}`} />
        ))}
      </Card>
      <Card title={`2. Pay ${due ? formatINR(due) : 'the fee'} to QAPDA`}>
        {bank ? (
          <View style={{ gap: 6 }}>
            <P>Account name: <P bold>{bank.account_name}</P></P>
            <P>Account number: <P bold>{bank.account_number}</P></P>
            <P>IFSC: <P bold>{bank.ifsc}</P>{bank.bank ? ` (${bank.bank})` : ''}</P>
            {bank.upi ? <P>UPI: <P bold>{bank.upi}</P></P> : null}
            <Button title="Copy account number" variant="ghost" onPress={() => void Clipboard.setStringAsync(bank.account_number)} />
          </View>
        ) : <Notice tone="warning">QAPDA has not added its bank details yet.</Notice>}
        <P muted size={14}>Pay by NEFT, RTGS, IMPS or UPI from your shop’s bank account. Keep the bank reference (UTR) from the payment.</P>
      </Card>
      <Card title="3. Tell QAPDA you have paid">
        <Field label="Bank reference (UTR)" autoCapitalize="characters" hint="As shown on your bank statement or payment app" value={utr} onChangeText={setUtr} />
        <Field label="Payment date" hint="YYYY-MM-DD" value={paidOn} onChangeText={setPaidOn} />
        {err && <Notice tone="danger">{err}</Notice>}
        <Button title="Send to QAPDA" busy={busy} disabled={!due} onPress={() => void submit()} />
        <P muted size={14}>QAPDA checks the bank statement and confirms, usually within one working day. Your purchase limit opens then.</P>
      </Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
