'use client';
/** "My sessions" (PRD 23), log out, and the idle logout (decision 0005: web apps after 12 hours). */
import { useEffect, useState } from 'react';
import { IDLE_LOGOUT_MS } from '@qapda/auth';
import { browserSupabase } from '@qapda/supabase';
import { Button, Card, CardContent, CardDescription, CardHeader, CardTitle, Notice } from '@qapda/ui';

interface SessionRow { id: string; created_at: string; last_active: string; user_agent: string | null; ip: string | null }

const when = (iso: string) => new Date(iso).toLocaleString('en-IN', { dateStyle: 'medium', timeStyle: 'short' });
function device(ua: string | null): string {
  if (!ua) return 'Unknown device';
  const os = /iPhone|iPad/.test(ua) ? 'iPhone/iPad' : /Android/.test(ua) ? 'Android' : /Windows/.test(ua) ? 'Windows' : /Mac OS/.test(ua) ? 'Mac' : /Linux/.test(ua) ? 'Linux' : 'Other';
  const browser = /Edg\//.test(ua) ? 'Edge' : /Chrome\//.test(ua) ? 'Chrome' : /Firefox\//.test(ua) ? 'Firefox' : /Safari\//.test(ua) ? 'Safari' : 'Browser';
  return `${browser} on ${os}`;
}

export function SessionsPanel() {
  const [rows, setRows] = useState<SessionRow[] | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [current, setCurrent] = useState<string | null>(null);

  async function load() {
    const sb = browserSupabase();
    const { data: s } = await sb.auth.getSession();
    const token = s.session?.access_token;
    if (token) {
      try { setCurrent(JSON.parse(atob(token.split('.')[1]!.replace(/-/g, '+').replace(/_/g, '/'))).session_id ?? null); } catch { /* ignore */ }
    }
    const { data, error } = await sb.schema('identity').rpc('my_sessions');
    if (error) setMsg(error.message);
    else setRows(data as SessionRow[]);
  }
  useEffect(() => { void load(); }, []);

  async function logoutOthers() {
    const { error } = await browserSupabase().auth.signOut({ scope: 'others' });
    setMsg(error ? error.message : 'Other devices are logged out.');
    await load();
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>My sessions</CardTitle>
        <CardDescription>Every device where you are logged in. Log out the others if you see one you don’t recognise.</CardDescription>
      </CardHeader>
      <CardContent className="flex flex-col gap-3">
        {rows === null ? <p className="text-sm text-muted-foreground">Loading…</p> : (
          <ul className="divide-y divide-border rounded-md border border-border">
            {rows.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-2 px-3 py-2 text-sm">
                <span className="font-medium">{device(r.user_agent)}{r.id === current ? ' · this device' : ''}</span>
                <span className="text-muted-foreground">Last active {when(r.last_active)}{r.ip ? ` · ${r.ip}` : ''}</span>
              </li>
            ))}
          </ul>
        )}
        {msg && <Notice>{msg}</Notice>}
        <div className="flex flex-wrap gap-2">
          <Button variant="outline" onClick={logoutOthers}>Log out other devices</Button>
          <LogoutButton />
        </div>
      </CardContent>
    </Card>
  );
}

export function LogoutButton({ label = 'Log out' }: { label?: string }) {
  return (
    <Button variant="ghost" onClick={async () => { await browserSupabase().auth.signOut({ scope: 'local' }); window.location.assign('/login'); }}>
      {label}
    </Button>
  );
}

const KEY = 'qapda.lastActive';
/** Logs the user out after 12 hours without activity on this device. */
export function IdleLogout({ limitMs = IDLE_LOGOUT_MS.web }: { limitMs?: number }) {
  useEffect(() => {
    const read = () => { try { return Number(localStorage.getItem(KEY) ?? Date.now()); } catch { return Date.now(); } };
    const touch = () => { try { localStorage.setItem(KEY, String(Date.now())); } catch { /* private mode */ } };
    if (Date.now() - read() > limitMs) void browserSupabase().auth.signOut({ scope: 'local' }).then(() => window.location.assign('/login'));
    touch();
    const events = ['pointerdown', 'keydown', 'scroll'] as const;
    let last = 0;
    const onActivity = () => { if (Date.now() - last > 60_000) { last = Date.now(); touch(); } };
    events.forEach((e) => window.addEventListener(e, onActivity, { passive: true }));
    const timer = window.setInterval(() => {
      if (Date.now() - read() > limitMs) void browserSupabase().auth.signOut({ scope: 'local' }).then(() => window.location.assign('/login'));
    }, 60_000);
    return () => { events.forEach((e) => window.removeEventListener(e, onActivity)); window.clearInterval(timer); };
  }, [limitMs]);
  return null;
}
