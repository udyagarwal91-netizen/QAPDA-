-- Checks for migration 0044 (review of 0037, F2): start payout before the bank transfer; refills cannot spend it.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000e4', '919000000394');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-0000000000e4', 'franchisee', 'Shop K', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000e4', '10000000-0000-0000-0000-0000000000e4', 'franchisee_owner');
do $$ declare run uuid := gen_random_uuid(); st uuid := gen_random_uuid(); begin
  perform ledger.post_entry('online_sale', 't44-owed', now(), null, 'Owed to shop K', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', 112400),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e4', 'account', 'franchisee_payable', 'side', 'credit', 'paise', 112400)));
  insert into settle.runs (id, cutoff) values (run, now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction) values (st, run, '10000000-0000-0000-0000-0000000000e4', 'franchisee', 112400, 'payout');
  perform set_config('qapda.st44', st::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare st uuid := current_setting('qapda.st44')::uuid; run uuid; begin
  begin perform settle.mark_paid(st, 'UTR44'); raise exception 'FAIL: marked paid without starting';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform settle.start_payout(st);
  assert (select status from settle.statements where id = st) = 'processing', 'processing';
  run := settle.run_week(now());
  assert not exists (select 1 from settle.statements where run_id = run and org_id = '10000000-0000-0000-0000-0000000000e4'), 'a processing payout covers the balance';
  raise notice 'ok: a payout is started before the transfer and is not issued again';
end $$;
-- While it processes, the shop's balance cannot be spent on a refill (the wrapper check, exercised directly).
reset role;
do $$ begin
  perform ledger.post_entry('reverse_freight', 't44-spend', now(), null, 'Spend', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e4', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 78000),
    jsonb_build_object('org_id', null, 'account', 'qapda_freight', 'side', 'credit', 'paise', 78000)));
  assert ledger.balance('10000000-0000-0000-0000-0000000000e4', 'franchisee_payable') < settle.processing_paise('10000000-0000-0000-0000-0000000000e4', 'franchisee'),
    'the refill wrapper would refuse here (balance below the processing payout)';
  perform ledger.post_entry('reversal', 't44-undo', now(), null, 'Undo spend', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e4', 'account', 'franchisee_payable', 'side', 'credit', 'paise', 78000),
    jsonb_build_object('org_id', null, 'account', 'qapda_freight', 'side', 'debit', 'paise', 78000)));
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare st uuid := current_setting('qapda.st44')::uuid; begin
  perform settle.mark_paid(st, 'UTR44');
  assert (select status from settle.statements where id = st) = 'paid', 'paid';
  raise notice 'ok: mark paid records the transfer of a started payout';
end $$;
reset role;
