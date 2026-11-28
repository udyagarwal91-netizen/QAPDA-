-- Checks for migration 0063 (decision 0040): a disputed overdue due does not block Refill; 3 fresh days after the decision.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000063d', '919000000473');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000063d', 'franchisee', 'Shop D63', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000063d', '10000000-0000-0000-0000-00000000063d', 'franchisee_owner');
do $$ declare run uuid := gen_random_uuid(); st uuid := gen_random_uuid(); begin
  perform ledger.post_entry('reverse_freight', 't63-freight', now(), null, 'Reverse freight (test)', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000063d', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 15000),
    jsonb_build_object('org_id', null, 'account', 'qapda_freight', 'side', 'credit', 'paise', 15000)));
  insert into settle.runs (id, cutoff, created_at) values (run, now(), now() - interval '4 days');
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction, due_by)
    values (st, run, '10000000-0000-0000-0000-00000000063d', 'franchisee', 15000, 'due', now() - interval '1 day');
  perform set_config('qapda.st63', st::text, false);
  assert settle.refill_blocked('10000000-0000-0000-0000-00000000063d'), 'overdue due blocks Refill';
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000063d', false);
select settle.dispute_statement(current_setting('qapda.st63')::uuid, 'The box was sent by the brand, not by me');
reset role;
do $$ begin
  assert not settle.refill_blocked('10000000-0000-0000-0000-00000000063d'), 'disputed: Refill not blocked';
  raise notice 'ok: a disputed due does not block Refill while QAPDA checks it';
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select settle.decide_dispute(current_setting('qapda.st63')::uuid, 'Scan log shows the shop sent the box; the due stands');
do $$ begin
  begin perform settle.recover_due(current_setting('qapda.st63')::uuid); raise exception 'FAIL: recovered at once after the decision';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like 'The shop has until%', sqlerrm; end;
  raise notice 'ok: after QAPDA decides, the shop has 3 fresh days before anything is taken from the fee';
end $$;
reset role;
do $$ begin
  assert (select due_by from settle.statements where id = current_setting('qapda.st63')::uuid) > now() + interval '2 days 23 hours', '3 days from the decision';
  assert not settle.refill_blocked('10000000-0000-0000-0000-00000000063d'), 'not overdue again yet';
end $$;
