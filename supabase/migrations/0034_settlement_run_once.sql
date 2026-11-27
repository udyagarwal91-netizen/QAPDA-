-- 0034 Proposed fix from the money review of PR #2 (docs/reviews/money-review-pr2.md, findings B1 and B2). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8).
--
-- B1: two day-30 closes running at the same moment (the scheduler and a staff click) both saw the same pieces and paid
--     the brand twice out of the shop's fee. Now one run at a time: a second run waits, then sees the pieces closed.
-- B2: each weekly run made statements from the whole balance, ignoring statements still open from an earlier run, so
--     the same money could be paid out (or charged as a due) twice. Now a run counts only what earlier open statements
--     do not already cover, one run at a time; and a payout is refused if the party's balance no longer covers it
--     (e.g. the shop spent its balance on a refill after the run).

create or replace function settle.run_day30(at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare g record; n int := 0; total bigint := 0; run uuid := gen_random_uuid();
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the day-30 close'; end if;
  perform pg_advisory_xact_lock(hashtext('settle.run_day30'));   -- one run at a time; the next statement sees the last run's closes
  for g in
    select d.brand_id, d.holder_id, case when (orders.piece_origin(d.origin_box, d.sku_id) ->> 'kind') = 'refill' then 'refill' else 'fee' end src,
           sum((orders.piece_origin(d.origin_box, d.sku_id) ->> 'brand_rate_paise')::bigint) amt, array_agg(d.serial) serials
      from inventory.pieces_due_day30(at) d group by 1, 2, 3
  loop
    perform ledger.post_entry('piece_day30_close', 'day30:' || run || ':' || g.brand_id || ':' || g.holder_id || ':' || g.src, at, null,
      array_length(g.serials, 1) || ' piece(s) past day 30', jsonb_build_array(
        jsonb_build_object('org_id', g.holder_id, 'account', case g.src when 'refill' then 'stock_clearing' else 'franchisee_fee_held' end, 'side', 'debit', 'paise', g.amt),
        jsonb_build_object('org_id', g.brand_id, 'account', 'brand_payable', 'side', 'credit', 'paise', g.amt)));
    perform inventory.close_pieces(g.serials, at);
    n := n + array_length(g.serials, 1); total := total + g.amt;
  end loop;
  insert into settle.day30_runs (id, run_at, run_by, pieces, brand_paise) values (run, at, auth.uid(), n, total);
  return jsonb_build_object('pieces', n, 'brand_paise', total);
end $$;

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
    if net > 0 then
      insert into settle.statements (run_id, org_id, party, amount_paise, direction)
        values (r, b.org_id, replace(b.kind, '_payable', ''), net, 'payout');
    elsif net < 0 and b.kind = 'franchisee_payable' then
      insert into settle.statements (run_id, org_id, party, amount_paise, direction, due_by)
        values (r, b.org_id, 'franchisee', -net, 'due', cutoff + interval '3 days');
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
  if ledger.balance(s.org_id, s.party || '_payable') < s.amount_paise then
    raise exception 'The balance has dropped since this statement was made — do not pay it; run the settlement again';
  end if;
  perform ledger.post_entry('payout', 'payout:' || statement, now(), null, 'Payout ' || trim(ref), jsonb_build_array(
    jsonb_build_object('org_id', s.org_id, 'account', s.party || '_payable', 'side', 'debit', 'paise', s.amount_paise),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', s.amount_paise)));
  update settle.statements set status = 'paid', reference = trim(ref), settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_paid', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise, 'ref', trim(ref)));
end $$;

revoke execute on function settle.run_day30(timestamptz), settle.run_week(timestamptz), settle.mark_paid(uuid, text) from public;
grant execute on function settle.run_day30(timestamptz), settle.run_week(timestamptz), settle.mark_paid(uuid, text) to authenticated, service_role;

-- A statement that should not be paid any more (the balance dropped, or it was made in error) is voided by QAPDA staff;
-- the next run then counts the party's balance afresh. No money posts (nothing was posted for an open statement).
alter table settle.statements drop constraint statements_status_check;
alter table settle.statements add constraint statements_status_check
  check (status in ('open', 'paid', 'collected', 'recovered', 'part_recovered', 'void'));
create or replace function settle.void_statement(statement uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can void statements'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Give a reason'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null then raise exception 'Statement not found'; end if;
  if s.status <> 'open' then raise exception 'This statement is already %', s.status; end if;
  if s.payment_id is not null then perform payments.void_if_open(s.payment_id, 'Statement voided'); end if;
  update settle.statements set status = 'void', settled_by = auth.uid(), settled_at = now(), reference = trim(reason) where id = statement;
  perform identity.audit(s.org_id, 'statement_voided', 'settle.statements:' || statement, null, jsonb_build_object('reason', trim(reason)));
end $$;
revoke execute on function settle.void_statement(uuid, text) from public;
grant execute on function settle.void_statement(uuid, text) to authenticated, service_role;
