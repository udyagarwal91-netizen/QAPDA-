-- 0048 Fix from the fresh review of 0037 (numbered 0038 on branch review/money-0037-fixes) (docs/reviews/money-review-pr2.md, "Fresh review of 0037", finding F1). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). No new business rule: a shop's due is what
-- its balance says it owes (PRD 20.4); this only stops charging more than that.
--
-- F1: 0037 refused pay_due / recover_due outright as soon as the shop's debt fell below the due — e.g. one ₹100 online
--     sale against a ₹3,000 due. The shop could not pay, staff could not recover, and Refill stayed blocked (the due was
--     past its date and the balance still negative) until staff noticed, cancelled and re-ran; the new due then got a
--     fresh 3 days, so a shop with a trickle of online sales was never recovered from. Now both take the smaller of the
--     due and the current debt; only a due the balance no longer shows at all (debt 0) is refused (staff cancel it).
--     The R1 protection stays: never more than the current debt leaves the fee or is charged.

create or replace function settle.pay_due(statement uuid, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; p jsonb; owed bigint;
begin
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' or not identity.can_act(s.org_id, array['franchisee_owner']) then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if pay_method not in ('upi', 'card') then raise exception 'Choose UPI or card'; end if;
  owed := least(s.amount_paise, greatest(-ledger.balance(s.org_id, 'franchisee_payable'), 0));
  if owed = 0 then raise exception 'You owe QAPDA nothing now — QAPDA will cancel this statement'; end if;
  if s.payment_id is not null then perform payments.void_if_open(s.payment_id, 'Replaced by a new payment'); end if;
  p := payments.start(s.org_id, 'due', statement, owed, pay_method);   -- due_paid posts the amount actually paid
  update settle.statements set payment_id = (p ->> 'id')::uuid where id = statement;
  return p;
end $$;

create or replace function settle.recover_due(statement uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; owed bigint; take bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can recover dues'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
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
