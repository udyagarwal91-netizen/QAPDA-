-- 0036 Fixes from the re-review of 0034 / 0035 (docs/reviews/money-review-pr2.md, "Re-review of 0034 / 0035"). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). No new business rule.
--
-- R1: a due made from an earlier balance could still be recovered from the fee (or paid) after the shop's balance had
--     recovered, turning fee money into a cash payout. Also a weekly run made a due when open payouts were merely stale.
--     Now a run never makes a payout bigger than the balance or a due bigger than the debt, and recover_due / pay_due
--     refuse a due the current balance no longer shows (staff void it; the next run counts afresh) — the same rule
--     0034 gave mark_paid.
-- R2: a payout marked paid while the shop pays a refill from its balance both went through (each saw the old balance).
--     mark_paid and recover_due now take the same per-party lock as orders.place_refill (0035).
-- N1: orders.place_refill (the 0035 wrapper) was executable by PUBLIC; 0020 had revoked that.

create or replace function settle.run_week(cutoff timestamptz default now()) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r uuid; b record; open_net bigint; net bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the settlement'; end if;
  perform pg_advisory_xact_lock(hashtext('settle.run_week'));
  insert into settle.runs (cutoff, created_by) values (cutoff, auth.uid()) returning id into r;
  for b in select * from ledger.party_balances(cutoff) order by kind, org_id loop
    -- What open statements of earlier runs already cover: payouts not yet paid (+), dues not yet paid or recovered (−).
    select coalesce(sum(case when s.direction = 'payout' then s.amount_paise else -s.amount_paise end), 0) into open_net
      from settle.statements s where s.org_id = b.org_id and s.party = replace(b.kind, '_payable', '') and s.status = 'open';
    net := b.balance_paise - open_net;
    -- Never pay out more than QAPDA owes now, never charge more than the party owes now. A stale open statement
    -- (the balance moved the other way) is refused at payment time and voided by staff; it must not breed its opposite.
    if least(net, b.balance_paise) > 0 then
      insert into settle.statements (run_id, org_id, party, amount_paise, direction)
        values (r, b.org_id, replace(b.kind, '_payable', ''), least(net, b.balance_paise), 'payout');
    elsif least(-net, -b.balance_paise) > 0 and b.kind = 'franchisee_payable' then
      insert into settle.statements (run_id, org_id, party, amount_paise, direction, due_by)
        values (r, b.org_id, 'franchisee', least(-net, -b.balance_paise), 'due', cutoff + interval '3 days');
    end if;
  end loop;
  perform identity.audit(null, 'settlement_run', 'settle.runs:' || r, null, jsonb_build_object('cutoff', cutoff,
    'statements', (select count(*) from settle.statements where run_id = r)));
  return r;
end $$;

create or replace function settle.mark_paid(statement uuid, ref text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can record payouts'; end if;
  if coalesce(trim(ref), '') = '' then raise exception 'Enter the bank reference (UTR) of the payout'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status <> 'open' then raise exception 'This payout is already %', s.status; end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));   -- same lock as orders.place_refill (0035)
  if ledger.balance(s.org_id, s.party || '_payable') < s.amount_paise then
    raise exception 'The balance has dropped since this statement was made — do not pay it; cancel it and run the settlement again';
  end if;
  perform ledger.post_entry('payout', 'payout:' || statement, now(), null, 'Payout ' || trim(ref), jsonb_build_array(
    jsonb_build_object('org_id', s.org_id, 'account', s.party || '_payable', 'side', 'debit', 'paise', s.amount_paise),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', s.amount_paise)));
  update settle.statements set status = 'paid', reference = trim(ref), settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_paid', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise, 'ref', trim(ref)));
end $$;

create or replace function settle.pay_due(statement uuid, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; p jsonb;
begin
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' or not identity.can_act(s.org_id, array['franchisee_owner']) then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if pay_method not in ('upi', 'card') then raise exception 'Choose UPI or card'; end if;
  if ledger.balance(s.org_id, 'franchisee_payable') > -s.amount_paise then
    raise exception 'Your balance has changed since this due was made — QAPDA will send a new statement';
  end if;
  if s.payment_id is not null then perform payments.void_if_open(s.payment_id, 'Replaced by a new payment'); end if;
  p := payments.start(s.org_id, 'due', statement, s.amount_paise, pay_method);
  update settle.statements set payment_id = (p ->> 'id')::uuid where id = statement;
  return p;
end $$;

create or replace function settle.recover_due(statement uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; take bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can recover dues'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if now() <= s.due_by then raise exception 'The shop has until % to pay', to_char(s.due_by at time zone 'Asia/Kolkata', 'DD Mon YYYY HH24:MI'); end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));
  if ledger.balance(s.org_id, 'franchisee_payable') > -s.amount_paise then
    raise exception 'The shop''s balance has changed since this due was made — do not recover it; cancel it and run the settlement again';
  end if;
  take := least(s.amount_paise, greatest(ledger.balance(s.org_id, 'franchisee_fee_held'), 0));
  if take > 0 then
    perform ledger.post_entry('due_recovered_from_fee', 'recover:' || statement, now(), null, 'Due recovered from the fee', jsonb_build_array(
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', take),
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', take)));
  end if;
  update settle.statements set status = case when take = s.amount_paise then 'recovered' else 'part_recovered' end, recovered_paise = take,
    settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'due_recovered', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise, 'recovered', take));
  return take;
end $$;

revoke execute on function orders.place_refill(uuid, jsonb, text) from public;
