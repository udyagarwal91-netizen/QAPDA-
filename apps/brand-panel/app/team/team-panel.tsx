'use client';
import { useEffect, useState, type FormEvent } from 'react';
import { inviteMember, invitableRoles, normaliseIndianMobile, removeMember, revokeInvitation, ROLE_LABEL, team, type Role, type TeamMember } from '@qapda/auth';
import { rpc } from '@qapda/auth-ui';
import { browserSupabase } from '@qapda/supabase';
import { Badge, Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Field, Input, Notice, Select } from '@qapda/ui';

interface Invite { id: string; phone: string; role: Role; invited_at: string }
const fmt = (p: string) => `+${p.slice(0, 2)} ${p.slice(2, 7)} ${p.slice(7)}`;
const ROLE_HELP: Partial<Record<Role, string>> = {
  catalog_manager: 'Products, SKUs, selling units, images. No settlements.',
  packing: 'Stickers, packing boxes, dispatch.',
  accounts: 'Invoices, settlements, wallet. Cannot edit products. Needs the authenticator app.',
  returns_desk: 'Receives and inspects returns.',
};

export function TeamPanel({ orgId, myId }: { orgId: string; myId: string }) {
  const [members, setMembers] = useState<TeamMember[]>([]);
  const [invites, setInvites] = useState<Invite[]>([]);
  const [phone, setPhone] = useState('');
  const [role, setRole] = useState<Role>('catalog_manager');
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  async function load() {
    const sb = browserSupabase();
    setMembers(await team(rpc(sb), orgId));
    const { data } = await sb.schema('identity').from('invitations').select('id, phone, role, invited_at')
      .eq('org_id', orgId).is('accepted_at', null).is('revoked_at', null).order('invited_at');
    setInvites((data ?? []) as Invite[]);
  }
  useEffect(() => { void load().catch((e: Error) => setMsg({ tone: 'danger', text: e.message })); }, []); // eslint-disable-line react-hooks/exhaustive-deps

  async function act(fn: () => Promise<unknown>, ok: string) {
    setBusy(true); setMsg(null);
    try { await fn(); setMsg({ tone: 'success', text: ok }); await load(); }
    catch (e) { setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong.' }); }
    finally { setBusy(false); }
  }

  const invite = (ev: FormEvent) => {
    ev.preventDefault();
    const n = normaliseIndianMobile(phone);
    if (!n.ok) { setMsg({ tone: 'danger', text: n.message }); return; }
    void act(() => inviteMember(rpc(browserSupabase()), orgId, n.value, role), `Invited ${fmt(n.value)} as ${ROLE_LABEL[role]}. They log in with that number.`).then(() => setPhone(''));
  };

  return (
    <>
      <Card>
        <CardHeader>
          <CardTitle>Invite a team member</CardTitle>
          <CardDescription>They get access the first time they log in with this number.</CardDescription>
        </CardHeader>
        <CardContent>
          <form onSubmit={invite} className="grid gap-4 sm:grid-cols-[1fr_1fr_auto] sm:items-end">
            <Field label="Mobile number"><Input inputMode="tel" value={phone} onChange={(e) => setPhone(e.target.value)} placeholder="98765 43210" /></Field>
            <Field label="Role" hint={ROLE_HELP[role]}>
              <Select value={role} onChange={(e) => setRole(e.target.value as Role)}>
                {invitableRoles('brand').map((r) => <option key={r} value={r}>{ROLE_LABEL[r]}</option>)}
              </Select>
            </Field>
            <Button type="submit" disabled={busy}>Invite</Button>
          </form>
        </CardContent>
      </Card>
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      <Card>
        <CardHeader><CardTitle>Team members</CardTitle></CardHeader>
        <CardContent>
          <ul className="divide-y divide-border rounded-md border border-border">
            {members.map((m) => (
              <li key={m.user_id + m.role} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                <span>{fmt(m.phone)}{m.user_id === myId ? ' (you)' : ''}</span>
                <span className="flex items-center gap-2">
                  <Badge tone="info">{ROLE_LABEL[m.role]}</Badge>
                  {m.role !== 'brand_owner' && (
                    <Button size="sm" variant="ghost" disabled={busy}
                      onClick={() => { if (confirm(`Remove ${fmt(m.phone)} as ${ROLE_LABEL[m.role]}? Their access ends immediately.`)) void act(() => removeMember(rpc(browserSupabase()), orgId, m.user_id, m.role), 'Removed. Their access has ended.'); }}>
                      Remove
                    </Button>
                  )}
                </span>
              </li>
            ))}
          </ul>
        </CardContent>
      </Card>
      {invites.length > 0 && (
        <Card>
          <CardHeader><CardTitle>Waiting to log in</CardTitle></CardHeader>
          <CardContent>
            <ul className="divide-y divide-border rounded-md border border-border">
              {invites.map((i) => (
                <li key={i.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                  <span>{fmt(i.phone)}</span>
                  <span className="flex items-center gap-2">
                    <Badge>{ROLE_LABEL[i.role]}</Badge>
                    <Button size="sm" variant="ghost" disabled={busy} onClick={() => void act(() => revokeInvitation(rpc(browserSupabase()), i.id), 'Invitation cancelled.')}>Cancel</Button>
                  </span>
                </li>
              ))}
            </ul>
          </CardContent>
        </Card>
      )}
    </>
  );
}
