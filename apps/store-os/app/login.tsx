/** Login: phone → SMS code → authenticator (franchisee owners must use it — decision 0005). */
import * as Clipboard from 'expo-clipboard';
import { router, useLocalSearchParams } from 'expo-router';
import { createElement, useEffect, useState } from 'react';
import { Linking, Platform } from 'react-native';
import { acceptMyInvitations, myLoginState, normaliseIndianMobile } from '@qapda/auth';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Field, Notice, P, Screen } from '../src/ui';

type Step = 'phone' | 'code' | 'mfa-setup' | 'mfa-code';

export default function Login() {
  const params = useLocalSearchParams<{ step?: string; owner?: string; next?: string }>();
  const next = typeof params.next === 'string' && params.next.startsWith('/') ? params.next : '/';
  const requireMfa = params.owner === '1';
  const [step, setStep] = useState<Step>('phone');
  const [phone, setPhone] = useState('');
  const [e164, setE164] = useState('');
  const [code, setCode] = useState('');
  const [factorId, setFactorId] = useState('');
  const [secret, setSecret] = useState('');
  const [uri, setUri] = useState('');
  const [qr, setQr] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const go = () => router.replace(next as '/');

  async function afterLogin() {
    await acceptMyInvitations(rpc());
    const state = await myLoginState(rpc());
    if (state.has_mfa || (!state.needs_mfa && !requireMfa)) return go();
    const { data, error: e } = await supabase.auth.mfa.listFactors();
    if (e) throw e;
    const verified = data.totp.find((f) => f.status === 'verified');
    if (verified) { setFactorId(verified.id); setStep('mfa-code'); return; }
    for (const f of data.all.filter((f) => f.factor_type === 'totp' && f.status !== 'verified')) await supabase.auth.mfa.unenroll({ factorId: f.id });
    const en = await supabase.auth.mfa.enroll({ factorType: 'totp', issuer: 'QAPDA', friendlyName: `QAPDA Store ${Date.now()}` });
    if (en.error) throw en.error;
    setFactorId(en.data.id); setSecret(en.data.totp.secret); setUri(en.data.totp.uri); setQr(en.data.totp.qr_code);
    setStep('mfa-setup');
  }

  useEffect(() => {
    if (params.step !== 'mfa') return;
    setBusy(true);
    afterLogin().catch((e: Error) => setError(e.message)).finally(() => setBusy(false));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [params.step]);

  async function run(fn: () => Promise<void>) {
    setBusy(true); setError(null);
    try { await fn(); } catch (e) { setError(e instanceof Error ? e.message : 'Something went wrong. Please try again.'); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand />
      {step === 'phone' && (
        <Card title="Log in">
          <P muted>We will send a 6-digit code to your mobile.</P>
          <Field label="Mobile number" keyboardType="phone-pad" autoComplete="tel" placeholder="98765 43210" value={phone} onChangeText={setPhone} />
          {error && <Notice tone="danger">{error}</Notice>}
          <Button title="Send code" busy={busy} onPress={() => run(async () => {
            const n = normaliseIndianMobile(phone);
            if (!n.ok) throw new Error(n.message);
            const { error: e } = await supabase.auth.signInWithOtp({ phone: '+' + n.value });
            if (e) throw e;
            setE164(n.value); setCode(''); setStep('code');
          })} />
        </Card>
      )}
      {step === 'code' && (
        <Card title="Enter the code">
          <P muted>Sent by SMS to +{e164.slice(0, 2)} {e164.slice(2, 7)} {e164.slice(7)}.</P>
          <Field label="6-digit code" keyboardType="number-pad" autoComplete="sms-otp" maxLength={6} value={code} onChangeText={(v) => setCode(v.replace(/\D/g, ''))} />
          {error && <Notice tone="danger">{error}</Notice>}
          <Button title="Log in" busy={busy} disabled={code.length !== 6} onPress={() => run(async () => {
            const { error: e } = await supabase.auth.verifyOtp({ phone: '+' + e164, token: code, type: 'sms' });
            if (e) throw new Error(/expired|invalid/i.test(e.message) ? 'Wrong or expired code. Check the SMS and try again.' : e.message);
            setCode('');
            await afterLogin();
          })} />
          <Button title="Use a different number" variant="ghost" onPress={() => { setStep('phone'); setError(null); }} />
        </Card>
      )}
      {step === 'mfa-setup' && (
        <Card title="Set up your authenticator app">
          <P muted>The shop owner handles money, so every login also needs a code from an authenticator app (Google Authenticator or Microsoft Authenticator). One-time set-up.</P>
          {Platform.OS === 'web' && qr
            ? createElement('img', { src: qr, alt: 'Authenticator set-up code', style: { width: 180, height: 180, alignSelf: 'center', margin: '0 auto', background: '#fff', padding: 8, borderRadius: 8 } })
            : null}
          {Platform.OS !== 'web' ? <Button title="Open my authenticator app" variant="outline" onPress={() => void Linking.openURL(uri)} /> : null}
          <P muted size={14}>Or enter this key in the app: {secret}</P>
          <Button title="Copy key" variant="ghost" onPress={() => void Clipboard.setStringAsync(secret)} />
          <Field label="6-digit code from the app" keyboardType="number-pad" maxLength={6} value={code} onChangeText={(v) => setCode(v.replace(/\D/g, ''))} />
          {error && <Notice tone="danger">{error}</Notice>}
          <Button title="Finish set-up" busy={busy} disabled={code.length !== 6} onPress={() => run(async () => {
            const { error: e } = await supabase.auth.mfa.challengeAndVerify({ factorId, code });
            if (e) throw new Error('Wrong code. Use the code your app shows now.');
            go();
          })} />
        </Card>
      )}
      {step === 'mfa-code' && (
        <Card title="Authenticator code">
          <P muted>Open your authenticator app and type the 6-digit QAPDA code.</P>
          <Field label="6-digit code" keyboardType="number-pad" maxLength={6} value={code} onChangeText={(v) => setCode(v.replace(/\D/g, ''))} />
          {error && <Notice tone="danger">{error}</Notice>}
          <Button title="Continue" busy={busy} disabled={code.length !== 6} onPress={() => run(async () => {
            const { error: e } = await supabase.auth.mfa.challengeAndVerify({ factorId, code });
            if (e) throw new Error('Wrong code. Use the code your app shows now.');
            go();
          })} />
        </Card>
      )}
    </Screen>
  );
}
