-- 0061 Fixes from the fresh money review of 0060 (docs/reviews/money-review-pr2.md, "Review of 0060"). Additive.
-- MONEY CODE (re-creates settle.statement_lines and settle.reconciliation; no posting, no payout or recovery change):
-- needs its own fresh review before merge (CLAUDE.md rule 8). No new business rule.
--
-- S1: a statement's lines did not add up to the statement. The lines are the movement since the previous statement,
--     but the statement amount is the balance at this cutoff less what earlier open statements already cover. A shop
--     owed ₹3,000 last week (not yet paid) and ₹2,000 more this week gets a ₹2,000 statement whose lines are +₹2,000;
--     after last week's ₹3,000 is paid, next week's lines show the −₹3,000 payout and a +₹1,000 sale against a ₹1,000
--     statement. Without the opening balance the party cannot tie lines to the amount, so correct statements get
--     disputed and held. Now each statement also returns opening_paise (balance at the previous statement's cutoff),
--     closing_paise (balance at this cutoff) and on_earlier_statements_paise, so that
--       opening + sum(lines) = closing   and   closing (or −closing for a due) − on_earlier_statements = amount.
-- R1: reconciliation flagged "ledger entry but payment not captured" whenever a shop retried a due payment
--     (pay_due voids the first attempt; both attempts carry the same due, so the voided one "had" the due's entry).
--     Now a payment that is not captured is flagged only if nothing captured for the same purpose and reference.
-- R2: reconciliation checked only that an entry exists, not its amount. Now the entry's gateway money (escrow debit
--     plus gateway fee debit, which every payment purpose posts as the full amount) must equal the payment amount.
-- W1: reconciliation read payments.payments and ledger.journal_entries directly from settle (rule 1). It now reads
--     them through payments.decided_between / payments.captured_exists and ledger.entry_gateway_paise.

-- Ledger: one party account's balance at a moment, by occurred_at (as ledger.party_balances, which the weekly run uses).
create or replace function ledger.balance_at(org uuid, account_kind text, at timestamptz) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(case when l.side = 'credit' then l.paise else -l.paise end), 0)::bigint
    from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
   where a.org_id = org and a.kind = account_kind and e.occurred_at <= at
$$;

-- Ledger: the gateway money an entry records (escrow debit + gateway fee debit on QAPDA's own accounts); null if no entry.
create or replace function ledger.entry_gateway_paise(key text) returns bigint
language sql stable security definer set search_path = '' as $$
  select case when e.id is null then null else coalesce(
           (select sum(l.paise) from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id
             where l.entry_id = e.id and l.side = 'debit' and a.org_id is null and a.kind in ('escrow_cash', 'gateway_fees')), 0)::bigint end
    from (select 1) one left join ledger.journal_entries e on e.idempotency_key = key
$$;

-- Payments: gateway payments decided in a period, and whether anything captured for a purpose and reference.
create or replace function payments.decided_between(from_ts timestamptz, to_ts timestamptz)
returns table (id uuid, purpose text, ref_id uuid, amount_paise bigint, fee_paise bigint, status text)
language sql stable security definer set search_path = '' as $$
  select x.id, x.purpose, x.ref_id, x.amount_paise, coalesce(x.fee_paise, 0), x.status
    from payments.payments x where x.decided_at >= from_ts and x.decided_at < to_ts
$$;
create or replace function payments.captured_exists(pay_purpose text, ref uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from payments.payments where purpose = pay_purpose and ref_id = ref and status = 'captured')
$$;

-- As 0060, plus the opening and closing balance (S1).
create or replace function settle.statement_lines(statement uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s settle.statements; cut timestamptz; prev timestamptz; acct text; opening bigint; closing bigint;
begin
  select * into s from settle.statements where id = statement;
  if s.id is null or not settle.can_see(s.org_id) then raise exception 'Statement not found'; end if;
  select cutoff into cut from settle.runs where id = s.run_id;
  select coalesce(max(r.cutoff), '-infinity'::timestamptz) into prev
    from settle.runs r join settle.statements s2 on s2.run_id = r.id
   where s2.org_id = s.org_id and s2.party = s.party and r.cutoff < cut;
  acct := s.party || '_payable';
  opening := ledger.balance_at(s.org_id, acct, prev);
  closing := ledger.balance_at(s.org_id, acct, cut);
  return jsonb_build_object('statement', s.id, 'from', prev, 'to', cut, 'amount_paise', s.amount_paise, 'direction', s.direction,
    'opening_paise', opening, 'closing_paise', closing,
    'on_earlier_statements_paise', case when s.direction = 'payout' then closing else -closing end - s.amount_paise,
    'lines', coalesce((select jsonb_agg(jsonb_build_object('at', x.occurred_at, 'kind', x.entry_kind, 'note', x.note, 'order_id', x.order_id,
                         'piece', x.piece_serial, 'paise', x.paise) order by x.occurred_at)
                        from ledger.party_lines(s.org_id, acct, prev, cut) x), '[]'::jsonb));
end $$;

-- As 0060, through the module functions (W1), without false alarms on retried payments (R1), checking amounts (R2).
create or replace function settle.reconciliation(day date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare a timestamptz := (day::timestamp at time zone 'Asia/Kolkata'); b timestamptz := ((day + 1)::timestamp at time zone 'Asia/Kolkata');
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff'; end if;
  return (with p as (
      select x.id, x.purpose, x.ref_id, x.amount_paise, x.fee_paise fee, x.status,
             case x.purpose when 'pos_sale' then 'pos:' || x.id when 'refill' then 'refill:' || x.ref_id when 'due' then 'due:' || x.ref_id
                            when 'b2c_order' then 'b2c-pay:' || x.ref_id when 'wallet' then 'wallet:' || x.ref_id end entry_key
        from payments.decided_between(a, b) x),
    m as (select p.*, ledger.entry_gateway_paise(p.entry_key) entry_paise from p),
    k as (select m.*, case
            when status = 'captured' and entry_paise is null then 'captured but no ledger entry'
            when status = 'captured' and entry_paise <> amount_paise then 'ledger entry amount differs from the payment'
            -- POS entries are keyed by the payment itself; the others by what is paid for, which a retry shares (R1).
            when status <> 'captured' and entry_paise is not null and (purpose = 'pos_sale' or not payments.captured_exists(purpose, ref_id))
              then 'ledger entry but payment not captured'
          end problem from m)
    select jsonb_build_object('day', day,
      'captured_count', count(*) filter (where status = 'captured'),
      'captured_paise', coalesce(sum(amount_paise) filter (where status = 'captured'), 0),
      'fees_paise', coalesce(sum(fee) filter (where status = 'captured'), 0),
      'by_purpose', coalesce((select jsonb_object_agg(purpose, t) from (select purpose, sum(amount_paise) t from k where status = 'captured' group by purpose) q), '{}'::jsonb),
      'mismatches', coalesce(jsonb_agg(jsonb_build_object('payment', id, 'purpose', purpose, 'amount_paise', amount_paise, 'status', status,
                     'entry_paise', entry_paise, 'problem', problem)) filter (where problem is not null), '[]'::jsonb))
      from k);
end $$;

revoke execute on function ledger.balance_at(uuid, text, timestamptz), ledger.entry_gateway_paise(text),
  payments.decided_between(timestamptz, timestamptz), payments.captured_exists(text, uuid) from public;
grant execute on function ledger.balance_at(uuid, text, timestamptz), ledger.entry_gateway_paise(text),
  payments.decided_between(timestamptz, timestamptz), payments.captured_exists(text, uuid) to service_role;
-- statement_lines and reconciliation keep 0060's grants (create or replace keeps them).
