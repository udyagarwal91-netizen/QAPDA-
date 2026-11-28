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

// Statements line by line, disputes and daily reconciliation (PRD 20.5; decision 0039).
export interface StatementLine { at: string; kind: string; note: string | null; order_id: string | null; piece: string | null; paise: Paise }
export interface StatementDetail { statement: string; from: string; to: string; amount_paise: Paise; direction: 'payout' | 'due'; lines: StatementLine[];
  /** 0061: balance at the previous statement's cutoff and at this one; opening + lines = closing. */
  opening_paise?: Paise; closing_paise?: Paise; on_earlier_statements_paise?: Paise }
export interface Dispute { statement_id: string; org_id: string; reason: string; raised_at: string; status: 'open' | 'decided'; decision: string | null }
export const statementLines = (c: RpcClient, statementId: string) => call<StatementDetail>(c, 'statement_lines', { statement: statementId });
export const disputeStatement = (c: RpcClient, statementId: string, reason: string) => call<void>(c, 'dispute_statement', { statement: statementId, reason });
export const decideDispute = (c: RpcClient, statementId: string, decision: string) => call<void>(c, 'decide_dispute', { statement: statementId, decision_text: decision });
export interface Reconciliation { day: string; captured_count: number; captured_paise: Paise; fees_paise: Paise; by_purpose: Record<string, Paise>;
  mismatches: Array<{ payment: string; purpose: string; amount_paise: Paise; status: string; problem: string; entry_paise?: Paise | null }> }
export const reconciliation = (c: RpcClient, day: string) => call<Reconciliation>(c, 'reconciliation', { day });
export const DISPUTE_DAYS = 7;
/** True while a statement made at `runAt` can still be disputed. */
export const canDispute = (runAt: string, now = Date.now()) => now - Date.parse(runAt) <= DISPUTE_DAYS * 86400_000;
/** CSV of a statement's lines (rupees with two decimals only for display; amounts are paise in the data). */
export function statementCsv(d: StatementDetail): string {
  const esc = (v: string) => (/[",\n]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);
  const rows = d.lines.map((l) => [l.at.slice(0, 19).replace('T', ' '), l.kind, l.note ?? '', l.order_id ?? '', l.piece ?? '', (l.paise / 100).toFixed(2)].map((x) => esc(String(x))).join(','));
  const r = (p: Paise) => (p / 100).toFixed(2);
  const head = d.opening_paise === undefined ? [] : [`,,Opening balance,,,${r(d.opening_paise)}`];
  const tail = d.closing_paise === undefined ? [] : [`,,Closing balance,,,${r(d.closing_paise)}`,
    ...(d.on_earlier_statements_paise ? [`,,On earlier statements,,,${r(d.on_earlier_statements_paise)}`] : [])];
  return ['date,type,description,order,piece,amount_rupees', ...head, ...rows, ...tail, `,,Statement ${d.direction},,,${r(d.amount_paise)}`].join('\n');
}
