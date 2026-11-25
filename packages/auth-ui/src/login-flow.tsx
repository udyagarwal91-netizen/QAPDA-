'use client';
/**
 * Login: phone → SMS code → (owners, accounts, QAPDA staff, franchisee owners) authenticator app.
 * The first time a money role logs in, it sets up the authenticator app here before reaching any screen.
 */
import { useEffect, useState, type FormEvent } from 'react';
import { acceptMyInvitations, myLoginState, normaliseIndianMobile } from '@qapda/auth';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice } from '@qapda/ui';
import { rpc } from './rpc';

type Step = 'phone' | 'code' | 'mfa-setup' | 'mfa-code';

/**
 * `requireMfa`: ask for the authenticator even if the user's current roles do not need it — used before someone
 * registers a brand or shop, because they become its owner (a money role) the moment it is created.
 */
export function LoginFlow({ appName, next = '/', startAt, requireMfa = false }: { appName: string; next?: string; startAt?: 'mfa'; requireMfa?: boolean }) {
  const [step, setStep] = useState<Step>('phone');
  const [phone, setPhone] = useState('');
  const [e164, setE164] = useState('');
  const [code, setCode] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [factorId, setFactorId] = useState('');
  const [qr, setQr] = useState('');
  const [secret, setSecret] = useState('');

  const go = () => window.location.assign(next.startsWith('/') ? next : '/');

  async function afterLogin() {
    const sb = browserSupabase();
    await acceptMyInvitations(rpc(sb));
    const state = await myLoginState(rpc(sb));
    if (state.has_mfa || (!state.needs_mfa && !requireMfa)) return go();
    const { data, error: e } = await sb.auth.mfa.listFactors();
    if (e) throw e;
    const verified = data.totp.find((f) => f.status === 'verified');
    if (verified) {
      setFactorId(verified.id);
      setStep('mfa-code');
      return;
    }
    // Remove half-finished set-ups, then start a fresh one.
    for (const f of data.all.filter((f) => f.factor_type === 'totp' && f.status !== 'verified')) {
      await sb.auth.mfa.unenroll({ factorId: f.id });
    }
    const enrolled = await sb.auth.mfa.enroll({ factorType: 'totp', issuer: 'QAPDA', friendlyName: `QAPDA ${new Date().toISOString().slice(0, 16)}` });
    if (enrolled.error) throw enrolled.error;
    setFactorId(enrolled.data.id);
    setQr(enrolled.data.totp.qr_code);
    setSecret(enrolled.data.totp.secret);
    setStep('mfa-setup');
  }

  useEffect(() => {
    if (startAt !== 'mfa') return;
    setBusy(true);
    afterLogin().catch((e: Error) => setError(e.message)).finally(() => setBusy(false));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [startAt]);

  async function run(fn: () => Promise<void>) {
    setBusy(true);
    setError(null);
    try {
      await fn();
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Something went wrong. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  const sendCode = (ev: FormEvent) => {
    ev.preventDefault();
    void run(async () => {
      const n = normaliseIndianMobile(phone);
      if (!n.ok) throw new Error(n.message);
      const { error: e } = await browserSupabase().auth.signInWithOtp({ phone: '+' + n.value });
      if (e) throw e;
      setE164(n.value);
      setCode('');
      setStep('code');
    });
  };

  const checkCode = (ev: FormEvent) => {
    ev.preventDefault();
    void run(async () => {
      const { error: e } = await browserSupabase().auth.verifyOtp({ phone: '+' + e164, token: code.trim(), type: 'sms' });
      if (e) throw new Error(e.message.includes('expired') || e.message.includes('invalid') ? 'Wrong or expired code. Check the SMS and try again.' : e.message);
      setCode('');
      await afterLogin();
    });
  };

  const checkAuthenticator = (ev: FormEvent) => {
    ev.preventDefault();
    void run(async () => {
      const { error: e } = await browserSupabase().auth.mfa.challengeAndVerify({ factorId, code: code.trim() });
      if (e) throw new Error(e.message.toLowerCase().includes('invalid') ? 'Wrong code. Use the 6-digit code shown in your authenticator app now.' : e.message);
      go();
    });
  };

  return (
    <div className="mx-auto flex min-h-dvh max-w-md flex-col justify-center gap-6 px-4 py-10">
      <div className="flex items-center gap-3">
        <span className="rounded-md bg-primary px-2 py-1 text-sm font-bold tracking-wide text-primary-foreground">QAPDA</span>
        <span className="font-semibold">{appName}</span>
      </div>
      <Card>
        {step === 'phone' && (
          <form onSubmit={sendCode}>
            <CardHeader>
              <CardTitle>Log in</CardTitle>
              <CardDescription>We will send a 6-digit code to your mobile.</CardDescription>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <Field label="Mobile number">
                <Input inputMode="tel" autoComplete="tel" placeholder="98765 43210" value={phone} onChange={(e) => setPhone(e.target.value)} required autoFocus />
              </Field>
              {error && <Notice tone="danger">{error}</Notice>}
              <Button type="submit" size="lg" disabled={busy}>{busy ? 'Sending…' : 'Send code'}</Button>
            </CardContent>
          </form>
        )}
        {step === 'code' && (
          <form onSubmit={checkCode}>
            <CardHeader>
              <CardTitle>Enter the code</CardTitle>
              <CardDescription>Sent by SMS to +{e164.slice(0, 2)} {e164.slice(2, 7)} {e164.slice(7)}.</CardDescription>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <Field label="6-digit code">
                <Input inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))} required autoFocus />
              </Field>
              {error && <Notice tone="danger">{error}</Notice>}
              <Button type="submit" size="lg" disabled={busy || code.length !== 6}>{busy ? 'Checking…' : 'Log in'}</Button>
              <Button type="button" variant="ghost" onClick={() => { setStep('phone'); setError(null); }}>Use a different number</Button>
            </CardContent>
          </form>
        )}
        {step === 'mfa-setup' && (
          <form onSubmit={checkAuthenticator}>
            <CardHeader>
              <CardTitle>Set up your authenticator app</CardTitle>
              <CardDescription>
                {requireMfa
                  ? 'Owners handle money, so every login also needs a code from an authenticator app (Google Authenticator, Microsoft Authenticator or similar). Set it up now, then register.'
                  : 'Your role handles money, so every login also needs a code from an authenticator app (Google Authenticator, Microsoft Authenticator or similar). This is a one-time set-up.'}
              </CardDescription>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <ol className="list-decimal space-y-1 pl-5 text-sm">
                <li>Open the authenticator app on your phone and tap “+” / “Add account”.</li>
                <li>Scan this code.</li>
                <li>Type the 6-digit code the app shows.</li>
              </ol>
              {qr && (
                // eslint-disable-next-line @next/next/no-img-element
                <img src={qr} alt="Authenticator set-up code" className="mx-auto size-48 rounded-md bg-white p-2" />
              )}
              <p className="text-xs text-muted-foreground break-all">Can’t scan? Enter this key in the app: <span className="font-mono">{secret}</span></p>
              <Field label="6-digit code from the app">
                <Input inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))} required />
              </Field>
              {error && <Notice tone="danger">{error}</Notice>}
              <Button type="submit" size="lg" disabled={busy || code.length !== 6}>{busy ? 'Checking…' : 'Finish set-up'}</Button>
            </CardContent>
          </form>
        )}
        {step === 'mfa-code' && (
          <form onSubmit={checkAuthenticator}>
            <CardHeader>
              <CardTitle>Authenticator code</CardTitle>
              <CardDescription>Open your authenticator app and type the 6-digit QAPDA code.</CardDescription>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <Field label="6-digit code">
                <Input inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ''))} required autoFocus />
              </Field>
              {error && <Notice tone="danger">{error}</Notice>}
              <Button type="submit" size="lg" disabled={busy || code.length !== 6}>{busy ? 'Checking…' : 'Continue'}</Button>
            </CardContent>
          </form>
        )}
      </Card>
      {busy && step === 'phone' && startAt === 'mfa' && <p className="text-center text-sm text-muted-foreground">Loading…</p>}
    </div>
  );
}
