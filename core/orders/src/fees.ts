/**
 * Franchisee fee by bank transfer (PRD 18.1, 18.3; decision 0009). The shop owner reports the transfer with its
 * bank reference (UTR); QAPDA staff confirm against the bank statement; the database then posts the ledger entry
 * `franchisee_fee_paid` exactly as core/ledger `franchiseeFeePaid` defines it.
 */
import { goodsLimit, type Paise } from '../../ledger/src/index';
import type { RpcClient } from '../../auth/src/index';

export interface FeeState {
  fee_paid_paise: number;
  limit_paise: number;
  tier_id: string | null;
  open_claim: { id: string; amount_paise: number; utr: string; paid_on: string; claimed_at: string } | null;
  last_rejection: { note: string; decided_at: string } | null;
}

export interface BankAccount { account_name: string; account_number: string; ifsc: string; bank?: string; upi?: string }

/** What the owner pays for a tier: the tier fee when joining, the difference when upgrading (PRD 18.3). */
export function feeDue(tierFee: Paise, alreadyPaid: Paise): Paise | null {
  return tierFee > alreadyPaid ? tierFee - alreadyPaid : null;
}

/** Limit after paying for a tier: always 2 × the total fee. */
export const limitAfter = (tierFee: Paise): Paise => goodsLimit(tierFee);

/** UTR as banks print it: 8–22 letters and digits; spaces and dashes are removed. */
export function normaliseUtr(input: string): { ok: true; value: string } | { ok: false; message: string } {
  const v = input.toUpperCase().replace(/[\s-]/g, '');
  return /^[A-Z0-9]{8,22}$/.test(v) ? { ok: true, value: v } : { ok: false, message: 'Enter the bank reference (UTR) exactly as on your bank statement — 8 to 22 letters and digits' };
}

/** Where the journey stands for the Store OS home screen. */
export type JoinStep = 'register' | 'kyc_review' | 'pay_fee' | 'fee_check' | 'ready';
export function joinStep(org: { status: string } | null, fee: FeeState | null): JoinStep {
  if (!org) return 'register';
  if (org.status !== 'approved') return 'kyc_review';
  if (fee?.open_claim) return 'fee_check';
  if (!fee || fee.fee_paid_paise === 0) return 'pay_fee';
  return 'ready';
}

async function call<T>(c: RpcClient, schema: string, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema(schema).rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}
export const feeState = (c: RpcClient, orgId: string) => call<FeeState>(c, 'franchise', 'fee_state', { franchisee: orgId });
export const claimFeePayment = (c: RpcClient, orgId: string, tierId: string, utr: string, paidOn: string) =>
  call<string>(c, 'franchise', 'claim_fee_payment', { franchisee: orgId, tier: tierId, bank_ref: utr, paid_date: paidOn });
export const confirmFeeClaim = (c: RpcClient, claimId: string, note: string) => call<string>(c, 'franchise', 'confirm_fee_claim', { claim: claimId, decision_note: note });
export const rejectFeeClaim = (c: RpcClient, claimId: string, note: string) => call<void>(c, 'franchise', 'reject_fee_claim', { claim: claimId, decision_note: note });
export const setBankSetting = (c: RpcClient, value: BankAccount) => call<void>(c, 'config', 'set_setting', { setting_key: 'qapda_bank_account', setting_value: value });

export const FEE_SWITCHES = { feePayment: 'franchise.fee_payment', storeApp: 'store.app' } as const;
