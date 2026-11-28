-- Checks for migration 0043 (review of 0037, finding F1): a stale open statement in the other direction does not make
-- every later weekly run issue another statement for the same money. Shop F; cutoff far ahead (see checks_0037).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare s uuid; begin
  for s in select id from settle.statements where org_id = '10000000-0000-0000-0000-00000000000f' and status = 'open' loop
    perform settle.void_statement(s, 'checks_0043 start');
  end loop;
end $$;
reset role;
create or replace function pg_temp.move_f(paise bigint) returns void language plpgsql as $$
begin
  perform ledger.post_entry('reversal', 'test-0043:' || gen_random_uuid(), now(), null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000f', 'account', 'franchisee_payable', 'side', case when paise > 0 then 'credit' else 'debit' end, 'paise', abs(paise)),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', case when paise > 0 then 'debit' else 'credit' end, 'paise', abs(paise))));
end $$;
select pg_temp.move_f(-3000 - ledger.balance('10000000-0000-0000-0000-00000000000f', 'franchisee_payable'));   -- F owes ₹30

set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; r uuid; begin
  r := settle.run_week(now() + interval '10 years');
  assert (select amount_paise from settle.statements where run_id = r and org_id = f and direction = 'due') = 3000, 'due of ₹30';
end $$;
reset role;
select pg_temp.move_f(5000);   -- online sales: QAPDA now owes F ₹20; the ₹30 due is stale and nobody has voided it

set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; r uuid; begin
  r := settle.run_week(now() + interval '10 years');
  assert (select amount_paise from settle.statements where run_id = r and org_id = f and direction = 'payout') = 2000, 'payout of the ₹20 owed';
  r := settle.run_week(now() + interval '10 years');
  assert not exists (select 1 from settle.statements where run_id = r and org_id = f), 'FAIL: a second run issued another payout for the same ₹20';
  assert (select count(*) from settle.statements where org_id = f and status = 'open' and direction = 'payout') = 1, 'one open payout';
  raise notice 'ok: a stale due does not breed a new payout every week';
end $$;
reset role;
select pg_temp.move_f(-6000);  -- F now owes ₹40: the ₹20 payout is stale; the ₹30 due is still open

set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; r uuid; begin
  r := settle.run_week(now() + interval '10 years');
  assert (select amount_paise from settle.statements where run_id = r and org_id = f and direction = 'due') = 1000,
    'new due is ₹40 owed − ₹30 already on an open due (the stale payout does not inflate it)';
  r := settle.run_week(now() + interval '10 years');
  assert not exists (select 1 from settle.statements where run_id = r and org_id = f), 'FAIL: a second run issued another due';
  perform settle.void_statement(s.id, 'checks_0043 end') from settle.statements s where s.org_id = f and s.status = 'open';
  raise notice 'ok: a stale payout does not breed a new due every week';
end $$;
reset role;
