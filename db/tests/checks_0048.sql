-- Checks for migration 0048 (fresh review of 0037, finding F1): a due the shop's debt has partly shrunk is still payable
-- and recoverable — for the current debt only, never more. Shop F; the cutoff is far ahead (as in checks_0037).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare s uuid; begin
  for s in select id from settle.statements where org_id = '10000000-0000-0000-0000-00000000000f' and status = 'open' loop
    perform settle.void_statement(s, 'checks_0048 start');
  end loop;
end $$;
reset role;
create or replace function pg_temp.move_f(paise bigint) returns void language plpgsql as $$   -- + QAPDA owes F more, − F owes more
begin
  perform ledger.post_entry('reversal', 'test-0048:' || gen_random_uuid(), now(), null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000f', 'account', 'franchisee_payable', 'side', case when paise > 0 then 'credit' else 'debit' end, 'paise', abs(paise)),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', case when paise > 0 then 'debit' else 'credit' end, 'paise', abs(paise))));
end $$;
create or replace function pg_temp.bal_f() returns bigint language sql as $$ select ledger.balance('10000000-0000-0000-0000-00000000000f', 'franchisee_payable') $$;

-- 1. ₹3,000 due; a ₹100 online sale comes in (debt ₹2,900); past the date. Recover takes ₹2,900, not ₹3,000, and not ₹0.
select pg_temp.move_f(-300000 - pg_temp.bal_f());
set role authenticated;
do $$ declare r uuid; begin
  r := settle.run_week(now() + interval '10 years');
  perform set_config('qapda.d38', (select id from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-00000000000f')::text, false);
  assert (select amount_paise from settle.statements where id = current_setting('qapda.d38')::uuid) = 300000, 'due of ₹3,000';
end $$;
reset role;
select pg_temp.move_f(10000);
update settle.statements set due_by = now() - interval '1 minute' where id = current_setting('qapda.d38')::uuid;
do $$ begin assert settle.refill_blocked('10000000-0000-0000-0000-00000000000f'), 'refill blocked while overdue'; end $$;
set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f'; fee bigint := (settle.my_balance(f) ->> 'fee_held_paise')::bigint; took bigint; begin
  took := settle.recover_due(current_setting('qapda.d38')::uuid);
  assert took = 290000, 'recovered the ₹2,900 still owed';
  assert (settle.my_balance(f) ->> 'fee_held_paise')::bigint = fee - 290000, 'fee down by ₹2,900 only';
  assert (settle.my_balance(f) ->> 'balance_paise')::bigint = 0, 'shop back to zero';
  assert (select status || ':' || recovered_paise from settle.statements where id = current_setting('qapda.d38')::uuid) = 'recovered:290000', 'marked recovered';
  assert not (settle.my_balance(f) ->> 'refill_blocked')::boolean, 'refill open again';
  raise notice 'ok: a partly-shrunk overdue due is recovered for the current debt';
end $$;
reset role;

-- 2. Two open dues (₹30 then ₹20); a ₹25 sale leaves ₹25 owed. First recover takes ₹25, the second is refused (owes nothing).
select pg_temp.move_f(-3000);
set role authenticated;
select set_config('qapda.r1', settle.run_week(now() + interval '10 years')::text, false);
reset role;
select pg_temp.move_f(-2000);
set role authenticated;
select set_config('qapda.r2', settle.run_week(now() + interval '10 years')::text, false);
reset role;
select pg_temp.move_f(2500);
update settle.statements set due_by = now() - interval '1 minute' where run_id in (current_setting('qapda.r1')::uuid, current_setting('qapda.r2')::uuid);
set role authenticated;
do $$ declare f constant uuid := '10000000-0000-0000-0000-00000000000f';
  d1 uuid := (select id from settle.statements where run_id = current_setting('qapda.r1')::uuid and org_id = f);
  d2 uuid := (select id from settle.statements where run_id = current_setting('qapda.r2')::uuid and org_id = f); begin
  assert (select amount_paise from settle.statements where id = d1) = 3000 and (select amount_paise from settle.statements where id = d2) = 2000, 'dues ₹30 and ₹20';
  assert settle.recover_due(d1) = 2500, 'first due recovers the ₹25 owed';
  begin perform settle.recover_due(d2); raise exception 'FAIL: recovered a due the shop no longer owes';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (settle.my_balance(f) ->> 'balance_paise')::bigint = 0, 'never past zero';
  perform settle.void_statement(d2, 'checks_0048: owes nothing');
  raise notice 'ok: several dues never recover more than the debt';
end $$;
reset role;

-- 3. The shop pays a partly-shrunk due: it is charged the ₹20 it owes, not the ₹30 on the statement; capture brings it to zero.
select pg_temp.move_f(-3000);
set role authenticated;
select set_config('qapda.r3', settle.run_week(now() + interval '10 years')::text, false);
reset role;
select pg_temp.move_f(1000);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$ declare p jsonb; begin
  p := settle.pay_due((select id from settle.statements where run_id = current_setting('qapda.r3')::uuid), 'upi');
  assert (p ->> 'amount_paise')::bigint = 2000, 'charged the ₹20 owed';
  perform set_config('qapda.p3', p ->> 'id', false);
end $$;
reset role;
select payments.capture(current_setting('qapda.p3')::uuid, 'test-0048');
do $$ begin
  assert pg_temp.bal_f() = 0, 'shop back to zero after paying';
  assert (select status from settle.statements where run_id = current_setting('qapda.r3')::uuid) = 'collected', 'due collected';
  raise notice 'ok: the shop pays only what it owes now';
end $$;
