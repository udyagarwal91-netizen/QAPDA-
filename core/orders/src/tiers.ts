/**
 * Franchisee fee tiers (PRD 18.1; decision 0007): fee from ₹10,000 to ₹10,00,000 in whole rupees; the purchase limit
 * is always exactly 2 × the fee. The database computes the limit itself; this is for screens and orders.
 */
import { goodsLimit, type Paise } from '../../ledger/src/index';
import type { RpcClient } from '../../auth/src/index';

export const MIN_TIER_FEE_PAISE: Paise = 10_000_00;
export const MAX_TIER_FEE_PAISE: Paise = 10_00_000_00;

export interface FeeTier { id: string; fee_paise: number; limit_paise: number; retired_at: string | null }

export const tierLimit = (fee: Paise): Paise => goodsLimit(fee);

export type TierCheck = { ok: true } | { ok: false; message: string };
export function checkTierFee(fee: Paise, existing: FeeTier[]): TierCheck {
  if (!Number.isSafeInteger(fee) || fee % 100 !== 0) return { ok: false, message: 'Enter the fee in whole rupees' };
  if (fee < MIN_TIER_FEE_PAISE || fee > MAX_TIER_FEE_PAISE) return { ok: false, message: 'Fee must be from ₹10,000 to ₹10,00,000' };
  if (existing.some((t) => t.fee_paise === fee && !t.retired_at)) return { ok: false, message: 'That tier already exists' };
  return { ok: true };
}

async function call<T>(c: RpcClient, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema('franchise').rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}
export const addFeeTier = (c: RpcClient, feePaise: number) => call<string>(c, 'add_fee_tier', { fee: feePaise });
export const retireFeeTier = (c: RpcClient, tierId: string) => call<void>(c, 'retire_fee_tier', { tier: tierId });
