-- 0060 Statements line by line, the 7-day dispute window with a hold, and daily reconciliation (PRD 20.5). Decision 0039.
-- Additive. MONEY CODE (re-creates settle.start_payout and settle.recover_due to add the hold): fresh review before merge.
--  - Each statement can be opened line by line: every ledger line of that party since its previous statement, with the
--    order and piece serial it came from ("disputes are settled from the scan log"). Downloadable as CSV from the apps.
--  - The party (shop owner, brand owner / accounts) may dispute a statement within 7 days of the run; after that it is
--    locked. While a dispute is open the statement is held: no payout is started and no due is recovered from the fee.
--    QAPDA staff decide the dispute with a note; any money correction is a separate reversing entry, as always.
--  - Reconciliation (staff): for a day, every captured gateway payment with the ledger entry it must have produced;
--    any payment without its entry (or an entry for a payment that is not captured) is flagged.

-- Ledger: one party's lines in a period (read only).
create or replace function ledger.party_lines(org uuid, account_kind text, from_ts timestamptz, to_ts timestamptz)
returns table (occurred_at timestamptz, entry_kind text, note text, order_id uuid, piece_serial text, paise bigint)
language sql stable security definer set search_path = '' as $$
  select e.occurred_at, e.kind, e.note, e.order_id, e.piece_serial::text,
         case when l.side = 'credit' then l.paise else -l.paise end
    from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
   where a.org_id = org and a.kind = account_kind and e.occurred_at > from_ts and e.occurred_at <= to_ts
   order by e.occurred_at, e.id
$$;

create or replace function settle.can_see(org uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select identity.is_qapda_staff() or identity.can_act(org, array['franchisee_owner', 'brand_owner', 'accounts'])
$$;

-- Lines of one statement: since the previous weekly run up to this run's cutoff.
create or replace function settle.statement_lines(statement uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s settle.statements; cut timestamptz; prev timestamptz;
begin
  select * into s from settle.statements where id = statement;
  if s.id is null or not settle.can_see(s.org_id) then raise exception 'Statement not found'; end if;
  select cutoff into cut from settle.runs where id = s.run_id;
  -- From this party's previous statement (any status), so the lines explain how its balance moved since then.
  select coalesce(max(r.cutoff), '-infinity'::timestamptz) into prev
    from settle.runs r join settle.statements s2 on s2.run_id = r.id
   where s2.org_id = s.org_id and s2.party = s.party and r.cutoff < cut;
  return jsonb_build_object('statement', s.id, 'from', prev, 'to', cut, 'amount_paise', s.amount_paise, 'direction', s.direction,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('at', x.occurred_at, 'kind', x.entry_kind, 'note', x.note, 'order_id', x.order_id,
                         'piece', x.piece_serial, 'paise', x.paise) order by x.occurred_at)
                        from ledger.party_lines(s.org_id, s.party || '_payable', prev, cut) x), '[]'::jsonb));
end $$;

create table settle.disputes (
  statement_id uuid primary key references settle.statements(id),
  org_id       uuid not null references identity.organisations(id),
  reason       text not null check (length(reason) between 5 and 1000),
  raised_by    uuid, raised_at timestamptz not null default now(),
  status       text not null default 'open' check (status in ('open', 'decided')),
  decision     text, decided_by uuid, decided_at timestamptz
);
alter table settle.disputes enable row level security;
create policy disputes_visible on settle.disputes for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on settle.disputes to authenticated;
grant all on settle.disputes to service_role;

create or replace function settle.disputed(statement uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from settle.disputes where statement_id = statement and status = 'open')
$$;

create or replace function settle.dispute_statement(statement uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; made timestamptz;
begin
  select * into s from settle.statements where id = statement for update;
  if s.id is null or not identity.can_act(s.org_id, array['franchisee_owner', 'brand_owner', 'accounts']) then raise exception 'Statement not found'; end if;
  select created_at into made from settle.runs where id = s.run_id;
  if now() > made + interval '7 days' then raise exception 'The 7-day dispute window for this statement has closed'; end if;
  if coalesce(length(trim(reason)), 0) < 5 then raise exception 'Say what is wrong (order or piece if you can)'; end if;
  if exists (select 1 from settle.disputes where statement_id = statement) then raise exception 'This statement is already disputed'; end if;
  insert into settle.disputes (statement_id, org_id, reason, raised_by) values (statement, s.org_id, trim(reason), auth.uid());
  perform identity.audit(s.org_id, 'statement_disputed', 'settle.statements:' || statement, null, jsonb_build_object('reason', trim(reason)));
end $$;

create or replace function settle.decide_dispute(statement uuid, decision_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare d settle.disputes;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff decide disputes'; end if;
  select * into d from settle.disputes where statement_id = statement for update;
  if d.statement_id is null or d.status <> 'open' then raise exception 'No open dispute on this statement'; end if;
  if coalesce(length(trim(decision_text)), 0) < 5 then raise exception 'Write the decision'; end if;
  update settle.disputes set status = 'decided', decision = trim(decision_text), decided_by = auth.uid(), decided_at = now() where statement_id = statement;
  perform identity.audit(d.org_id, 'statement_dispute_decided', 'settle.statements:' || statement, null, jsonb_build_object('decision', trim(decision_text)));
end $$;

-- Holds: no payout started and no due recovered while a dispute is open (otherwise as 0044 / 0048).
create or replace function settle.start_payout(statement uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can pay out'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status <> 'open' then raise exception 'This payout is already %', s.status; end if;
  if settle.disputed(statement) then raise exception 'This statement is disputed — QAPDA must decide the dispute before paying'; end if;   -- 0060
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

create or replace function settle.recover_due(statement uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; owed bigint; take bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can recover dues'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if settle.disputed(statement) then raise exception 'This statement is disputed — QAPDA must decide the dispute before recovering it'; end if;   -- 0060
  if now() <= s.due_by then raise exception 'The shop has until % to pay', to_char(s.due_by at time zone 'Asia/Kolkata', 'DD Mon YYYY HH24:MI'); end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));   -- same lock as orders.place_refill (0035)
  owed := least(s.amount_paise, greatest(-ledger.balance(s.org_id, 'franchisee_payable'), 0));
  if owed = 0 then
    raise exception 'The shop owes nothing now — do not recover it; cancel this statement';
  end if;
  take := least(owed, settle.fee_free(s.org_id));   -- only the fee no open piece still needs (0038 build / decision 0028)
  if take > 0 then
    perform ledger.post_entry('due_recovered_from_fee', 'recover:' || statement, now(), null, 'Due recovered from the fee', jsonb_build_array(
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', take),
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', take)));
  end if;
  -- 'recovered' when everything still owed on this due came from the fee; 'part_recovered' when the fee fell short.
  update settle.statements set status = case when take = owed then 'recovered' else 'part_recovered' end, recovered_paise = take,
    settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'due_recovered', 'settle.statements:' || statement, null,
    jsonb_build_object('amount_paise', s.amount_paise, 'owed_paise', owed, 'recovered', take, 'fee_reserved', settle.fee_reserved(s.org_id)));
  return take;
end $$;

-- Daily reconciliation: captured gateway payments of a day (IST) and the ledger entry each must have produced.
create or replace function settle.reconciliation(day date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare a timestamptz := (day::timestamp at time zone 'Asia/Kolkata'); b timestamptz := ((day + 1)::timestamp at time zone 'Asia/Kolkata');
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff'; end if;
  return (with p as (
      select x.id, x.purpose, x.amount_paise, coalesce(x.fee_paise, 0) fee, x.status, x.decided_at,
             case x.purpose when 'pos_sale' then 'pos:' || x.id when 'refill' then 'refill:' || x.ref_id when 'due' then 'due:' || x.ref_id
                            when 'b2c_order' then 'b2c-pay:' || x.ref_id when 'wallet' then 'wallet:' || x.ref_id end entry_key
        from payments.payments x where x.decided_at >= a and x.decided_at < b),
    m as (select p.*, exists (select 1 from ledger.journal_entries e where e.idempotency_key = p.entry_key) has_entry from p)
    select jsonb_build_object('day', day,
      'captured_count', count(*) filter (where status = 'captured'),
      'captured_paise', coalesce(sum(amount_paise) filter (where status = 'captured'), 0),
      'fees_paise', coalesce(sum(fee) filter (where status = 'captured'), 0),
      'by_purpose', coalesce((select jsonb_object_agg(purpose, t) from (select purpose, sum(amount_paise) t from m where status = 'captured' group by purpose) q), '{}'::jsonb),
      'mismatches', coalesce(jsonb_agg(jsonb_build_object('payment', id, 'purpose', purpose, 'amount_paise', amount_paise, 'status', status,
                     'problem', case when status = 'captured' then 'captured but no ledger entry' else 'ledger entry but payment not captured' end))
                     filter (where (status = 'captured') <> has_entry), '[]'::jsonb))
      from m);
end $$;

revoke execute on function ledger.party_lines(uuid, text, timestamptz, timestamptz), settle.can_see(uuid), settle.disputed(uuid) from public;
grant execute on function ledger.party_lines(uuid, text, timestamptz, timestamptz), settle.can_see(uuid), settle.disputed(uuid) to service_role;
revoke execute on function settle.statement_lines(uuid), settle.dispute_statement(uuid, text), settle.decide_dispute(uuid, text), settle.reconciliation(date) from public;
grant execute on function settle.statement_lines(uuid), settle.dispute_statement(uuid, text), settle.decide_dispute(uuid, text), settle.reconciliation(date) to authenticated, service_role;
