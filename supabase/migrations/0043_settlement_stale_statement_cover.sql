-- 0043 Fix (numbered 0039 on the review branch) from the review of 0037 (docs/reviews/money-review-pr2.md, "Review of 0037", finding F1). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). No new business rule. Posts no money.
--
-- F1: 0037's run_week netted open payouts against open dues. A stale open due (the shop's balance has since turned
--     positive) therefore made every later run issue another payout for the same money: owed ₹2,000 with a stale
--     ₹3,000 due open gave a ₹2,000 payout on run 2, another ₹2,000 on run 3, and so on. The database refuses the
--     second one at mark_paid, but staff make the bank transfer before they record it, so the cash could leave twice.
--     Now a run counts only open statements in the same direction as the balance: a payout covers a payout, a due
--     covers a due. An open statement in the other direction is stale by definition (0037 refuses to pay, collect or
--     recover it) and is left for staff to void.

create or replace function settle.run_week(cutoff timestamptz default now()) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r uuid; b record; open_pay bigint; open_due bigint; amt bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the settlement'; end if;
  perform pg_advisory_xact_lock(hashtext('settle.run_week'));
  insert into settle.runs (cutoff, created_by) values (cutoff, auth.uid()) returning id into r;
  for b in select * from ledger.party_balances(cutoff) order by kind, org_id loop
    select coalesce(sum(s.amount_paise) filter (where s.direction = 'payout'), 0),
           coalesce(sum(s.amount_paise) filter (where s.direction = 'due'), 0)
      into open_pay, open_due
      from settle.statements s where s.org_id = b.org_id and s.party = replace(b.kind, '_payable', '') and s.status = 'open';
    if b.balance_paise > 0 then
      amt := b.balance_paise - open_pay;            -- QAPDA owes: only open payouts already cover it
      if amt > 0 then
        insert into settle.statements (run_id, org_id, party, amount_paise, direction)
          values (r, b.org_id, replace(b.kind, '_payable', ''), amt, 'payout');
      end if;
    elsif b.balance_paise < 0 and b.kind = 'franchisee_payable' then
      amt := -b.balance_paise - open_due;           -- the shop owes: only open dues already cover it
      if amt > 0 then
        insert into settle.statements (run_id, org_id, party, amount_paise, direction, due_by)
          values (r, b.org_id, 'franchisee', amt, 'due', cutoff + interval '3 days');
      end if;
    end if;
  end loop;
  perform identity.audit(null, 'settlement_run', 'settle.runs:' || r, null, jsonb_build_object('cutoff', cutoff,
    'statements', (select count(*) from settle.statements where run_id = r)));
  return r;
end $$;
