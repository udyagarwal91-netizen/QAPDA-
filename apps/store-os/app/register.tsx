/** Shop registration and KYC (PRD 3.1). The owner sets up the authenticator first (decision 0005). */
import * as DocumentPicker from 'expo-document-picker';
import { Redirect, router } from 'expo-router';
import { useEffect, useState } from 'react';
import { checkGstin, checkPan, gstinMatchesPan, myLoginState, registerOrganisation } from '@qapda/auth';
import { rpc, supabase } from '../src/supabase';
import { Brand, Button, Card, Field, Notice, P, Screen } from '../src/ui';

export default function Register() {
  const [ready, setReady] = useState<'loading' | 'mfa' | 'ok' | 'has-shop'>('loading');
  const [f, setF] = useState({ name: '', gstin: '', pan: '', person: '', address: '', email: '' });
  const [docs, setDocs] = useState<DocumentPicker.DocumentPickerAsset[]>([]);
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const set = (k: keyof typeof f) => (v: string) => setF({ ...f, [k]: v });

  useEffect(() => {
    myLoginState(rpc()).then((st) => {
      if (st.memberships.some((m) => m.kind === 'franchisee')) setReady('has-shop');
      else setReady(st.has_mfa ? 'ok' : 'mfa');
    }).catch(() => setReady('mfa'));
  }, []);
  if (ready === 'has-shop') return <Redirect href="/" />;
  if (ready === 'mfa') return <Redirect href="/login?step=mfa&owner=1&next=/register" />;

  async function pick() {
    const r = await DocumentPicker.getDocumentAsync({ type: ['application/pdf', 'image/*'], multiple: true, copyToCacheDirectory: true });
    if (!r.canceled) setDocs([...docs, ...r.assets]);
  }

  async function submit() {
    setErr(null);
    const g = checkGstin(f.gstin); const p = checkPan(f.pan);
    if (!f.name.trim()) return setErr('Shop name is required');
    if (!g.ok) return setErr(g.message);
    if (!p.ok) return setErr(p.message);
    if (!gstinMatchesPan(g.value, p.value)) return setErr('This PAN does not match the GST number');
    if (!f.person.trim()) return setErr('Name of the authorised person is required');
    if (!docs.length) return setErr('Add the GST certificate and PAN card');
    setBusy(true);
    try {
      const orgId = await registerOrganisation(rpc(), 'franchisee', f.name.trim(), {
        gstin: g.value, pan: p.value, authorised_person: f.person.trim(), address: f.address.trim(), email: f.email.trim(),
      });
      const paths: string[] = [];
      for (const d of docs) {
        const body = d.file ?? (await (await fetch(d.uri)).arrayBuffer());
        const path = `${orgId}/${Date.now()}-${d.name.replace(/[^A-Za-z0-9._-]/g, '_')}`;
        const up = await supabase.storage.from('kyc-documents').upload(path, body, { contentType: d.mimeType ?? 'application/octet-stream' });
        if (up.error) throw new Error(`Upload failed for ${d.name}: ${up.error.message}`);
        paths.push(path);
      }
      const att = await supabase.schema('identity').rpc('attach_kyc_documents', { target: orgId, paths });
      if (att.error) throw new Error(att.error.message);
      router.replace('/');
    } catch (e) { setErr(e instanceof Error ? e.message : 'Something went wrong'); } finally { setBusy(false); }
  }

  return (
    <Screen>
      <Brand subtitle="Register your shop" />
      <Card>
        <P muted>QAPDA checks these details and your documents before you can buy.</P>
        <Field label="Shop name" value={f.name} onChangeText={set('name')} />
        <Field label="GST number" autoCapitalize="characters" hint="15 characters, e.g. 27AAPFU0939F1ZV" value={f.gstin} onChangeText={set('gstin')} />
        <Field label="PAN" autoCapitalize="characters" hint="Must match the GST number" value={f.pan} onChangeText={set('pan')} />
        <Field label="Authorised person" value={f.person} onChangeText={set('person')} />
        <Field label="Shop address" value={f.address} onChangeText={set('address')} />
        <Field label="Email (optional)" keyboardType="email-address" autoCapitalize="none" value={f.email} onChangeText={set('email')} />
        <Button title={docs.length ? `Documents: ${docs.length} added — add more` : 'Add GST certificate and PAN card'} variant="outline" onPress={() => void pick()} />
        {docs.map((d) => <P key={d.uri} muted size={14}>• {d.name}</P>)}
        {err && <Notice tone="danger">{err}</Notice>}
        <Button title="Submit for approval" busy={busy} onPress={() => void submit()} />
      </Card>
      <Button title="Back" variant="ghost" onPress={() => router.replace('/')} />
    </Screen>
  );
}
