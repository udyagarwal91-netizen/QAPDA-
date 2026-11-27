-- Checks for migration 0037 (re-review of 0034 / 0035, findings R1 and N1): a weekly run never makes a payout bigger
-- than the balance or a due bigger than the debt, and a due the balance no longer shows cannot be recovered from the fee
-- or paid. (R2, a payout racing a refill from the balance, needs two sessions — tested by hand, see the review.)
-- Shop F; the cutoff is far ahead so the run sees every entry the balance check sees.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare s uuid; begin   -- start from no open statements for F
  for s in select id from settle.statements where org_id = '10000000-0000-0000-0000-00000000000f' and status = 'open' loop
    perform settle.void_statement(s, 'checks_0037 start');
  end loop;
end $$;
reset role;
create or replace function pg_temp.move_f(paise bigint) returns void language plpgsql as $$   -- + QAPDA owes F more, − F owes more
begin
  perform ledger.post_entry('reversal', 'test-0037:' || gen_random_uuid(), now(), null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000f', 'account', 'franchisee_payable', 'side', case when paise > 0 then 'credit' else 'debit' end, 'paise', abs(paise)),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', case when paise > 0 then 'debit' else 'credit' end, 'paise', abs(paise))));
end $$;
select pg_temp.move_f(-500 - ledger.balance('10000000-0000-0000-0000-00000000000f', 'franchisee_payable'));   -- F owes ₹5

set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; r uuid; begin
  r := settle.run_week(now() + interval '10 years');
  assert (select amount_paise from settle.statements where run_id = r and org_id = f and direction = 'due') = 500, 'due of ₹5';
  perform set_config('qapda.due37', (select id from settle.statements where run_id = r and org_id = f)::text, false);
end $$;
reset role;
select pg_temp.move_f(800);   -- online sales: QAPDA now owes F ₹3, the ₹5 due is stale
update settle.statements set due_by = now() - interval '1 minute' where id = current_setting('qapda.due37')::uuid;

set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; r uuid; fee bigint; begin
  r := settle.run_week(now() + interval '10 years');
  assert (select amount_paise from settle.statements where run_id = r and org_id = f and direction = 'payout') = 300,
    'payout is the ₹3 owed, not ₹8 (balance + the stale due)';
  fee := (settle.my_balance(f) ->> 'fee_held_paise')::bigint;
  begin perform settle.recover_due(current_setting('qapda.due37')::uuid); raise exception 'FAIL: recovered a stale due from the fee';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (settle.my_balance(f) ->> 'fee_held_paise')::bigint = fee, 'fee untouched';
  raise notice 'ok: a stale due is not recovered from the fee, and a payout is never more than the balance';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform settle.pay_due(current_setting('qapda.due37')::uuid, 'upi'); raise exception 'FAIL: shop asked to pay a stale due';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: the shop is not asked to pay a due its balance no longer shows';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; p uuid; r uuid; begin
  perform settle.void_statement(current_setting('qapda.due37')::uuid, 'Balance changed');
  p := (select id from settle.statements where org_id = f and direction = 'payout' and status = 'open');
  perform set_config('qapda.pay37', p::text, false);
end $$;
reset role;
select pg_temp.move_f(-1300);   -- the balance falls below the open ₹3 payout: F now owes ₹10

set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; r uuid; begin
  begin perform settle.mark_paid(current_setting('qapda.pay37')::uuid, 'UTR0037'); raise exception 'FAIL: paid a stale payout';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := settle.run_week(now() + interval '10 years');
  assert (select amount_paise from settle.statements where run_id = r and org_id = f and direction = 'due') = 1000,
    'due is the ₹10 owed, not ₹13 (debt + the stale payout)';
  perform settle.void_statement(current_setting('qapda.pay37')::uuid, 'checks_0037 end');
  perform settle.void_statement((select id from settle.statements where run_id = r and org_id = f), 'checks_0037 end');
  raise notice 'ok: a stale payout is refused and does not inflate the next due';
end $$;
reset role;
do $$ begin
  assert not exists (select 1 from pg_proc p, aclexplode(p.proacl) a where p.oid = 'orders.place_refill(uuid, jsonb, text)'::regprocedure and a.grantee = 0),
    'refill not executable by PUBLIC';
  assert has_function_privilege('authenticated', 'orders.place_refill(uuid, jsonb, text)', 'execute'), 'refill still open to shops';
  raise notice 'ok: refill callable by signed-in shops only';
end $$;
