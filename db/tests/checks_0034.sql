-- Checks for migration 0034 (money review of PR #2, findings B1 and B2): a weekly run never re-counts money that an
-- open statement of an earlier run already covers, and a payout is refused once the balance no longer covers it.
-- (Two day-30 closes at the same moment are serialised by a lock; that needs two sessions, tested by hand — see the review.)
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
reset role;
do $$ begin   -- brand A is owed ₹75 more
  perform ledger.post_entry('piece_day30_close', 'test-0034-brand', now() - interval '1 minute', null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000f', 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', 7500),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'account', 'brand_payable', 'side', 'credit', 'paise', 7500)));
end $$;
set role authenticated;
do $$ declare a constant uuid := '10000000-0000-0000-0000-00000000000a'; r1 uuid; r2 uuid; bal bigint; s1 settle.statements; begin
  bal := (settle.my_balance(a) ->> 'balance_paise')::bigint;
  assert bal > 0, 'brand A is owed money';
  r1 := settle.run_week(now());
  r2 := settle.run_week(now());
  select * into s1 from settle.statements where run_id = r1 and org_id = a;
  assert s1.amount_paise = bal and s1.direction = 'payout', 'first run pays the balance';
  assert not exists (select 1 from settle.statements where run_id = r2 and org_id = a), 'second run does not pay the same money again';
  raise notice 'ok: a second weekly run does not repeat a payout that is still open';
  perform set_config('qapda.r1', r1::text, false);
end $$;
reset role;
do $$ begin   -- the brand's balance drops (e.g. a correction) before the payout is made
  perform ledger.post_entry('reversal', 'test-0034-drop', now(), null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'account', 'brand_payable', 'side', 'debit', 'paise', 2500),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000f', 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 2500)));
end $$;
set role authenticated;
do $$ declare a constant uuid := '10000000-0000-0000-0000-00000000000a'; st uuid := (select id from settle.statements where run_id = current_setting('qapda.r1')::uuid and org_id = a);
              r3 uuid; begin
  begin perform settle.start_payout(st); raise exception 'FAIL: paid more than the balance';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform settle.void_statement(st, 'Balance changed');
  assert (select status from settle.statements where id = st) = 'void', 'voided';
  r3 := settle.run_week(now());
  assert (select amount_paise from settle.statements where run_id = r3 and org_id = a) = (settle.my_balance(a) ->> 'balance_paise')::bigint, 'new run pays the new balance';
  perform settle.start_payout((select id from settle.statements where run_id = r3 and org_id = a));   -- 0044
  perform settle.mark_paid((select id from settle.statements where run_id = r3 and org_id = a), 'UTR0034B');
  assert (settle.my_balance(a) ->> 'balance_paise')::bigint = 0, 'brand paid exactly once';
  raise notice 'ok: a payout the balance no longer covers is refused; voided and re-run, the brand is paid exactly once';
end $$;
reset role;
