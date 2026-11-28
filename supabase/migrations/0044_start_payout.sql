-- 0044 "Start payout" before the bank transfer (review of 0037, finding F2). Additive. MONEY CODE: needs a fresh review
-- before merge (CLAUDE.md rule 8). No new business rule; posts no new kind of entry. Decision 0033.
--
-- F2: staff make the bank transfer before they press "Mark paid". If the shop refilled from its balance in between, the
--     payout was refused after the money had already left. Now:
--       1. "Start payout" (before the transfer): under the shop lock, the balance must cover this payout and any other
--          payout already started; the statement becomes 'processing'. Large payouts need a second person (0039):
--          one approves, a different one starts / pays.
--       2. While a payout is processing, refill-from-balance may spend only the balance above it.
--       3. "Mark paid" (after the transfer) records the bank reference; only a processing payout can be marked paid.
--       4. "Cancel statement" also releases a processing payout (if the transfer did not happen).
--     This is also the shape RazorpayX payouts need (initiate, then confirm).

alter table settle.statements drop constraint statements_status_check;
alter table settle.statements add constraint statements_status_check
  check (status in ('open', 'processing', 'paid', 'collected', 'recovered', 'part_recovered', 'void'));
alter table settle.statements add column started_by uuid;
alter table settle.statements add column started_at timestamptz;

-- Money of a party already being paid out to its bank.
create or replace function settle.processing_paise(org uuid, party_kind text) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(amount_paise), 0)::bigint from settle.statements
   where org_id = org and party = party_kind and direction = 'payout' and status = 'processing'
$$;

create or replace function settle.start_payout(statement uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can pay out'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status <> 'open' then raise exception 'This payout is already %', s.status; end if;
  if s.amount_paise > settle.approval_threshold() then
    if s.approved_by is null then raise exception 'Payouts above % need a second approval first', '₹' || to_char(settle.approval_threshold() / 100.0, 'FM99,99,99,990'); end if;
    if s.approved_by = auth.uid() then raise exception 'A different staff member must pay a payout you approved'; end if;
  end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));   -- same lock as orders.place_refill (0035)
  if ledger.balance(s.org_id, s.party || '_payable') - settle.processing_paise(s.org_id, s.party) < s.amount_paise then
    raise exception 'The balance no longer covers this payout — do not pay it; cancel it and run the settlement again';
  end if;
  update settle.statements set status = 'processing', started_by = auth.uid(), started_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_started', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise));
end $$;

create or replace function settle.mark_paid(statement uuid, ref text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can record payouts'; end if;
  if coalesce(trim(ref), '') = '' then raise exception 'Enter the bank reference (UTR) of the payout'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status = 'open' then raise exception 'Press "Start payout" before making the bank transfer'; end if;
  if s.status <> 'processing' then raise exception 'This payout is already %', s.status; end if;
  if s.amount_paise > settle.approval_threshold() and (s.approved_by is null or s.approved_by = auth.uid()) then
    raise exception 'A different staff member must pay a payout you approved';
  end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));
  -- Refills cannot spend a processing payout, so this holds unless something else charged the shop meanwhile.
  if ledger.balance(s.org_id, s.party || '_payable') < s.amount_paise then
    raise exception 'The balance is now below this payout — tell QAPDA accounts before recording it';
  end if;
  perform ledger.post_entry('payout', 'payout:' || statement, now(), null, 'Payout ' || trim(ref), jsonb_build_array(
    jsonb_build_object('org_id', s.org_id, 'account', s.party || '_payable', 'side', 'debit', 'paise', s.amount_paise),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', s.amount_paise)));
  update settle.statements set status = 'paid', reference = trim(ref), settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_paid', 'settle.statements:' || statement, null,
    jsonb_build_object('amount_paise', s.amount_paise, 'ref', trim(ref), 'approved_by', s.approved_by, 'started_by', s.started_by));
end $$;

-- Cancel also releases a payout that was started but not transferred.
create or replace function settle.void_statement(statement uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can void statements'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Give a reason'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null then raise exception 'Statement not found'; end if;
  if s.status not in ('open', 'processing') then raise exception 'This statement is already %', s.status; end if;
  if s.payment_id is not null then perform payments.void_if_open(s.payment_id, 'Statement voided'); end if;
  update settle.statements set status = 'void', settled_by = auth.uid(), settled_at = now(), reference = trim(reason) where id = statement;
  perform identity.audit(s.org_id, 'statement_voided', 'settle.statements:' || statement, null, jsonb_build_object('reason', trim(reason), 'was', s.status));
end $$;

-- Weekly run: a processing payout covers the balance like an open one (otherwise as 0043).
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
      from settle.statements s where s.org_id = b.org_id and s.party = replace(b.kind, '_payable', '') and s.status in ('open', 'processing');
    if b.balance_paise > 0 then
      amt := b.balance_paise - open_pay;
      if amt > 0 then
        insert into settle.statements (run_id, org_id, party, amount_paise, direction)
          values (r, b.org_id, replace(b.kind, '_payable', ''), amt, 'payout');
      end if;
    elsif b.balance_paise < 0 and b.kind = 'franchisee_payable' then
      amt := -b.balance_paise - open_due;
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

-- Refill from the balance may not spend money already being paid out (wrapper from 0035, plus this check).
create or replace function orders.place_refill(franchisee uuid, lines jsonb, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || franchisee));
  r := orders.place_refill_unlocked(franchisee, lines, pay_method);
  if pay_method = 'balance' and ledger.balance(franchisee, 'franchisee_payable') < settle.processing_paise(franchisee, 'franchisee') then
    raise exception 'Part of your balance (%) is being paid to your bank — pay this refill by UPI or card',
      '₹' || to_char(settle.processing_paise(franchisee, 'franchisee') / 100.0, 'FM99,99,99,990.00');
  end if;
  return r;
end $$;

revoke execute on function settle.processing_paise(uuid, text) from public;
grant execute on function settle.start_payout(uuid) to authenticated;
grant execute on all functions in schema settle, orders to service_role;
