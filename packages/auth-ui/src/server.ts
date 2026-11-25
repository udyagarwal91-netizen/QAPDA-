import 'server-only';
import { redirect } from 'next/navigation';
import { myLoginState, type LoginState, type Role } from '@qapda/auth';
import { serverSupabase } from '@qapda/supabase/server';
import { rpc } from './rpc';

export interface Session {
  userId: string;
  phone: string;
  state: LoginState;
  /** Roles that count now (money roles only after the authenticator step). */
  roles: Role[];
}

/** For protected pages: logged in, and past the authenticator step if the role needs it. Otherwise → /login. */
export async function requireSession(path: string): Promise<Session> {
  const sb = await serverSupabase();
  const { data } = await sb.auth.getUser();
  if (!data.user) redirect(`/login?next=${encodeURIComponent(path)}`);
  const state = await myLoginState(rpc(sb));
  if (state.needs_mfa && !state.has_mfa) redirect(`/login?step=mfa&next=${encodeURIComponent(path)}`);
  return { userId: data.user.id, phone: data.user.phone ?? '', state, roles: state.memberships.map((m) => m.role) };
}
