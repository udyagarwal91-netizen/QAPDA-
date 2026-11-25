'use client';
import { useState, type FormEvent } from 'react';
import { AUTH_SWITCHES, checkGstin, checkPan, gstinMatchesPan, registerOrganisation } from '@qapda/auth';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase, switchOn } from '@qapda/supabase';
import { Button, Card, CardContent, Field, Input, Notice, Select } from '@qapda/ui';

export function RegisterForm() {
  const [f, setF] = useState({ name: '', gstin: '', pan: '', authorised_person: '', authorised_id_type: 'aadhaar', email: '', address: '' });
  const [files, setFiles] = useState<FileList | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const set = (k: keyof typeof f) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });

  async function submit(ev: FormEvent) {
    ev.preventDefault();
    const errs: Record<string, string> = {};
    const g = checkGstin(f.gstin);
    const p = checkPan(f.pan);
    if (!f.name.trim()) errs.name = 'Brand name is required';
    if (!g.ok) errs.gstin = g.message;
    if (!p.ok) errs.pan = p.message;
    if (g.ok && p.ok && !gstinMatchesPan(g.value, p.value)) errs.pan = 'This PAN does not match the GST number';
    if (!f.authorised_person.trim()) errs.authorised_person = 'Name of the authorised person is required';
    if (!files || files.length === 0) errs.files = 'Upload at least the GST certificate and PAN card';
    setErrors(errs);
    if (Object.keys(errs).length || !g.ok || !p.ok) return;
    setBusy(true);
    setMsg(null);
    try {
      const sb = browserSupabase();
      if (!(await switchOn(sb, AUTH_SWITCHES.selfRegistration))) throw new Error('Registration is not open yet.');
      const orgId = await registerOrganisation(rpc(sb), 'brand', f.name.trim(), {
        gstin: g.value, pan: p.value, authorised_person: f.authorised_person.trim(),
        authorised_id_type: f.authorised_id_type as 'aadhaar', email: f.email.trim(), address: f.address.trim(),
      });
      const paths: string[] = [];
      for (const file of Array.from(files!)) {
        const path = `${orgId}/${Date.now()}-${file.name.replace(/[^A-Za-z0-9._-]/g, '_')}`;
        const up = await sb.storage.from('kyc-documents').upload(path, file, { upsert: false });
        if (up.error) throw new Error(`Upload failed for ${file.name}: ${up.error.message}`);
        paths.push(path);
      }
      const att = await sb.schema('identity').rpc('attach_kyc_documents', { target: orgId, paths });
      if (att.error) throw new Error(att.error.message);
      // As Brand Owner you now need the authenticator app.
      window.location.assign('/login?step=mfa&next=/');
    } catch (e) {
      setMsg(e instanceof Error ? e.message : 'Something went wrong.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <Card>
      <CardContent className="pt-5">
        <form onSubmit={submit} className="flex flex-col gap-4">
          <Field label="Brand name" error={errors.name}><Input value={f.name} onChange={set('name')} /></Field>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="GST number" error={errors.gstin} hint="15 characters, e.g. 27AAPFU0939F1ZV">
              <Input value={f.gstin} onChange={set('gstin')} autoCapitalize="characters" />
            </Field>
            <Field label="PAN" error={errors.pan} hint="Must match the GST number">
              <Input value={f.pan} onChange={set('pan')} autoCapitalize="characters" />
            </Field>
          </div>
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Authorised person" error={errors.authorised_person}><Input value={f.authorised_person} onChange={set('authorised_person')} /></Field>
            <Field label="Their ID">
              <Select value={f.authorised_id_type} onChange={set('authorised_id_type')}>
                <option value="aadhaar">Aadhaar</option><option value="mobile">Mobile</option><option value="other">Other</option>
              </Select>
            </Field>
          </div>
          <Field label="Email"><Input type="email" value={f.email} onChange={set('email')} /></Field>
          <Field label="Business address"><Input value={f.address} onChange={set('address')} /></Field>
          <Field label="KYC documents" error={errors.files} hint="GST certificate, PAN card, cancelled cheque. PDF or photo. Only QAPDA can see them.">
            <Input type="file" multiple accept=".pdf,image/*" onChange={(e) => setFiles(e.target.files)} className="h-auto py-2" />
          </Field>
          {msg && <Notice tone="danger">{msg}</Notice>}
          <Button type="submit" size="lg" disabled={busy}>{busy ? 'Submitting…' : 'Submit for approval'}</Button>
        </form>
      </CardContent>
    </Card>
  );
}
