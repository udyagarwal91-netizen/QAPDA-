/**
 * What apps call for login, KYC, team and bank actions. Each call goes to a database function that checks the
 * caller and writes an audit event (migration 0008); apps never write these tables directly.
 * The client passed in is the logged-in user's Supabase client (public key only).
 */
import type { OrgKind, Role } from './roles';

/** Minimal shape of a Supabase client, so this module does not depend on a specific SDK version. */
export interface RpcClient {
  schema(name: string): { rpc(fn: string, args?: Record<string, unknown>): PromiseLike<{ data: unknown; error: { message: string } | null }> };
}

export class AuthActionError extends Error {}

async function call<T>(client: RpcClient, fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await client.schema('identity').rpc(fn, args);
  if (error) throw new AuthActionError(friendly(error.message));
  return data as T;
}

/** Database messages are already written for people; strip technical prefixes. */
export function friendly(message: string): string {
  return message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, '').trim() || 'Something went wrong. Please try again.';
}

export interface Membership { org_id: string; org_name: string; kind: OrgKind; status: string; role: Role }
export interface LoginState { needs_mfa: boolean; has_mfa: boolean; memberships: Membership[] }

export const myLoginState = (c: RpcClient) => call<LoginState>(c, 'my_login_state');
export const acceptMyInvitations = (c: RpcClient) => call<number>(c, 'accept_my_invitations');

export interface KycDetails {
  gstin: string;
  pan: string;
  legal_name?: string;
  authorised_person: string;
  authorised_id_type?: 'aadhaar' | 'mobile' | 'other';
  email?: string;
  phone?: string;
  address?: string;
  documents?: string[];
}

export const registerOrganisation = (c: RpcClient, kind: Exclude<OrgKind, 'qapda'>, name: string, kyc: KycDetails) =>
  call<string>(c, 'register_organisation', { org_kind: kind, org_name: name, kyc });
export const resubmitKyc = (c: RpcClient, orgId: string, kyc: KycDetails) =>
  call<string>(c, 'resubmit_kyc', { target: orgId, kyc });
export const decideKyc = (c: RpcClient, applicationId: string, decision: 'approved' | 'rejected', note: string) =>
  call<void>(c, 'decide_kyc', { application: applicationId, decision, decision_note: note });
export const setOrgStatus = (c: RpcClient, orgId: string, status: 'approved' | 'suspended' | 'exited', reason: string) =>
  call<void>(c, 'set_org_status', { target: orgId, new_status: status, reason });

export const inviteMember = (c: RpcClient, orgId: string, phoneE164: string, role: Role) =>
  call<string>(c, 'invite_member', { target: orgId, phone_e164: phoneE164, member_role: role });
export const revokeInvitation = (c: RpcClient, invitationId: string) => call<void>(c, 'revoke_invitation', { invitation: invitationId });
export const removeMember = (c: RpcClient, orgId: string, userId: string, role: Role) =>
  call<void>(c, 'remove_member', { target: orgId, member: userId, member_role: role });
export interface TeamMember { user_id: string; phone: string; role: Role; added_at: string }
export const team = (c: RpcClient, orgId: string) => call<TeamMember[]>(c, 'team', { target: orgId });

/** Returns when the new account starts receiving payouts (24 hours later). */
export const setBankAccount = (c: RpcClient, orgId: string, holder: string, account: string, ifsc: string) =>
  call<string>(c, 'set_bank_account', { target: orgId, holder, account, bank_ifsc: ifsc });

export const logKycDocumentView = (c: RpcClient, orgId: string, path: string) =>
  call<void>(c, 'log_kyc_document_view', { target: orgId, path });

/** KYC document links expire after 5 minutes (specs/auth). */
export const KYC_LINK_SECONDS = 300;

/** QAPDA staff: the audit log, newest first (migration 0024). */
export interface AuditRow { at: string; action: string; target: string; org: string | null; by: string | null; before: unknown; after: unknown }
export async function auditLog(c: RpcClient, action?: string, max = 200): Promise<AuditRow[]> {
  const { data, error } = await c.schema('identity').rpc('audit_log', { only_action: action ?? null, max_rows: max });
  if (error) throw new Error(error.message);
  return (data ?? []) as AuditRow[];
}
