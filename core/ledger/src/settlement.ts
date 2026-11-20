/**
 * Weekly settlement (PRD 20.4, Architecture Section 7).
 * Input: every posted entry up to the cutoff (sales are only posted after their
 * return window closes, so everything here is payable).
 * Output: payouts, dues and the journal entries that record them.
 */
import { Paise } from './money';
import { AccountKind, JournalEntry, balances, entry } from './journal';

export const DUE_DAYS = 3;

export interface SettlementOptions {
  runId: string;
  cutoff: string; // ISO timestamp; entries after it wait for next week
  /** Payouts above this need a second admin approval. */
  approvalThreshold: Paise;
}

export interface Payout {
  party: 'brand' | 'franchisee' | 'rider';
  orgId: string;
  amount: Paise;
  needsSecondApproval: boolean;
}

export interface Due {
  franchiseeId: string;
  amount: Paise;
  dueBy: string;
}

export interface SettlementPlan {
  runId: string;
  cutoff: string;
  payouts: Payout[];
  dues: Due[];
  payoutEntries: JournalEntry[];
}

const PARTY: Partial<Record<AccountKind, Payout['party']>> = {
  brand_payable: 'brand',
  franchisee_payable: 'franchisee',
  rider_payable: 'rider',
};

export function planWeeklySettlement(all: JournalEntry[], o: SettlementOptions): SettlementPlan {
  const inWeek = all.filter((e) => e.occurredAt <= o.cutoff);
  const bal = balances(inWeek);
  const payouts: Payout[] = [];
  const dues: Due[] = [];
  const dueBy = new Date(Date.parse(o.cutoff) + DUE_DAYS * 864e5).toISOString();

  for (const [key, amount] of [...bal.entries()].sort()) {
    const [kind, orgId] = key.split(':') as [AccountKind, string];
    const party = PARTY[kind];
    if (!party || amount === 0) continue;
    if (amount > 0) payouts.push({ party, orgId, amount, needsSecondApproval: amount > o.approvalThreshold });
    else if (party === 'franchisee') dues.push({ franchiseeId: orgId, amount: -amount, dueBy });
  }

  const payoutEntries = payouts.map((p) =>
    entry(
      { kind: 'payout', occurredAt: o.cutoff, idempotencyKey: `${o.runId}:payout:${p.party}:${p.orgId}` },
      [
        [{ kind: `${p.party}_payable` as AccountKind, orgId: p.orgId }, 'debit', p.amount],
        [{ kind: 'escrow_cash' }, 'credit', p.amount],
      ],
    ),
  );
  return { runId: o.runId, cutoff: o.cutoff, payouts, dues, payoutEntries };
}

/**
 * A due not paid by its date is recovered from the franchisee fee (PRD 20.4).
 * Returns the recovery entry and whether Refill must stay blocked (fee did not cover it all).
 */
export function recoverOverdueDue(
  d: Due,
  feeHeld: Paise,
  now: string,
  runId: string,
): { entry: JournalEntry | null; uncovered: Paise; refillBlocked: boolean } {
  if (now <= d.dueBy) return { entry: null, uncovered: d.amount, refillBlocked: false };
  const take = Math.min(d.amount, feeHeld);
  const e =
    take > 0
      ? entry({ kind: 'due_recovered_from_fee', occurredAt: now, idempotencyKey: `${runId}:recover:${d.franchiseeId}` }, [
          [{ kind: 'franchisee_fee_held', orgId: d.franchiseeId }, 'debit', take],
          [{ kind: 'franchisee_payable', orgId: d.franchiseeId }, 'credit', take],
        ])
      : null;
  // Refill is blocked whenever a due went unpaid; it reopens when the retailer is back in credit.
  return { entry: e, uncovered: d.amount - take, refillBlocked: true };
}
