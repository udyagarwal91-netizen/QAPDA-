/** Calls the settlement database functions (migration 0022). Each checks who is calling. */
import type { RpcClient } from '../../auth/src/index';
import type { Paise } from './money';

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('settle').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}
export interface Statement { id: string; run_id: string; org_id: string; party: 'brand' | 'franchisee' | 'rider'; amount_paise: Paise; direction: 'payout' | 'due';
  due_by: string | null; status: 'open' | 'paid' | 'collected' | 'recovered' | 'part_recovered' | 'void' | 'processing'; reference: string | null; settled_at: string | null; recovered_paise: Paise | null }
export interface MyBalance { balance_paise: Paise; fee_held_paise: Paise; refill_blocked: boolean }
export const runDay30 = (c: RpcClient) => call<{ pieces: number; brand_paise: Paise }>(c, 'run_day30', {});
export const runWeek = (c: RpcClient) => call<string>(c, 'run_week', {});
export const markPaid = (c: RpcClient, statementId: string, ref: string) => call<void>(c, 'mark_paid', { statement: statementId, ref });
export const recoverDue = (c: RpcClient, statementId: string) => call<Paise>(c, 'recover_due', { statement: statementId });
export const payDue = (c: RpcClient, statementId: string, method: 'upi' | 'card') =>
  call<{ id: string; amount_paise: number; test_mode: boolean; gateway_order_id: string }>(c, 'pay_due', { statement: statementId, pay_method: method });
/** Before the bank transfer: reserves the money so the shop cannot spend it on a refill meanwhile (decision 0033). */
export const startPayout = (c: RpcClient, statementId: string) => call<void>(c, 'start_payout', { statement: statementId });
export const approvePayout = (c: RpcClient, statementId: string) => call<void>(c, 'approve_payout', { statement: statementId });
/** Payouts above this need a second QAPDA staff member to approve before another one pays (PRD 20.5; decision 0029). */
export const approvalThreshold = (c: RpcClient) => call<Paise>(c, 'approval_threshold', {});
export const voidStatement = (c: RpcClient, statementId: string, reason: string) => call<void>(c, 'void_statement', { statement: statementId, reason });
export const myBalance = (c: RpcClient, orgId: string) => call<MyBalance>(c, 'my_balance', { org: orgId });
export const STATEMENT_STATUS: Record<Statement['status'], string> = {
  open: 'Open', paid: 'Paid', collected: 'Paid by the shop', recovered: 'Recovered from the fee', part_recovered: 'Partly recovered from the fee', void: 'Cancelled by QAPDA', processing: 'Payout started',
};
export const SETTLE_SWITCH = 'settle.statements';
