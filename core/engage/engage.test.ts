import { describe, expect, it } from 'vitest';
import { costBefore, rechargeProblem, type Wallet } from './src/index';

const w: Wallet = { balance_paise: 1000, low: false,
  rates: { ai_description: 500, ai_attributes: 300, ai_model_image: 2000, ai_background: 1000, whatsapp_message: 50, ad_day: 20000, low_balance_paise: 20000 } };

describe('engage', () => {
  it('shows the cost before an action', () => {
    expect(costBefore(w, 'ai_description')).toEqual({ cost: 500, enough: true, after: 500 });
    expect(costBefore(w, 'ai_model_image').enough).toBe(false);
    expect(costBefore(w, 'whatsapp_message', 30)).toEqual({ cost: 1500, enough: false, after: -500 });
  });
  it('checks the recharge amount', () => {
    expect(rechargeProblem('499')).toBe('Recharge at least ₹500');
    expect(rechargeProblem('12.5')).toBe('Enter the amount in whole rupees');
    expect(rechargeProblem('1000')).toBeNull();
  });
});
