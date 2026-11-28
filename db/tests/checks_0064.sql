-- Checks from the fresh money review of 0063 (docs/reviews/money-review-pr2.md, "Review of 0063"). Tests only, no migration.
-- A decision restarts the clock only on an open due; a part-recovered or paid due keeps its date; one dispute per statement.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000064d', '919000000474');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000064d', 'franchisee', 'Shop D64', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000064d', '10000000-0000-0000-0000-00000000064d', 'franchisee_owner');
do $$ declare run uuid := gen_random_uuid(); run2 uuid := gen_random_uuid(); pr uuid := gen_random_uuid(); pd uuid := gen_random_uuid(); begin
  -- The shop owes ₹1,500; ₹1,000 of a ₹2,500 due was recovered from the fee (part_recovered), and an older ₹500 due was paid.
  perform ledger.post_entry('reverse_freight', 't64-freight', now(), null, 'Reverse freight (test)', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000064d', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 150000),
    jsonb_build_object('org_id', null, 'account', 'qapda_freight', 'side', 'credit', 'paise', 150000)));
  insert into settle.runs (id, cutoff, created_at) values (run, now() - interval '5 days', now() - interval '5 days'),
    (run2, now() - interval '6 days', now() - interval '6 days');
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction, due_by, status, recovered_paise)
    values (pr, run, '10000000-0000-0000-0000-00000000064d', 'franchisee', 250000, 'due', now() - interval '2 days', 'part_recovered', 100000),
           (pd, run2, '10000000-0000-0000-0000-00000000064d', 'franchisee', 50000, 'due', now() - interval '2 days', 'paid', 0);
  perform set_config('qapda.pr64', pr::text, false);
  perform set_config('qapda.pd64', pd::text, false);
  assert settle.refill_blocked('10000000-0000-0000-0000-00000000064d'), 'part-recovered overdue due blocks Refill';
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000064d', false);
select settle.dispute_statement(current_setting('qapda.pr64')::uuid, 'The ₹2,500 box was the brand''s, not mine');
select settle.dispute_statement(current_setting('qapda.pd64')::uuid, 'I paid this twice');
reset role;
do $$ begin
  assert not settle.refill_blocked('10000000-0000-0000-0000-00000000064d'), 'open dispute: the part-recovered due does not block Refill';
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select settle.decide_dispute(current_setting('qapda.pr64')::uuid, 'Scan log shows the shop sent the box; the due stands');
select settle.decide_dispute(current_setting('qapda.pd64')::uuid, 'Paid once only; nothing to refund');
reset role;
do $$ begin
  assert (select due_by from settle.statements where id = current_setting('qapda.pr64')::uuid) < now(), 'part-recovered due keeps its date';
  assert (select due_by from settle.statements where id = current_setting('qapda.pd64')::uuid) < now(), 'paid due keeps its date';
  assert (select status from settle.statements where id = current_setting('qapda.pd64')::uuid) = 'paid', 'paid due stays paid';
  assert settle.refill_blocked('10000000-0000-0000-0000-00000000064d'), 'after the decision the part-recovered due blocks Refill again';
  raise notice 'ok: a decision gives fresh days only to an open due; part-recovered and paid dues are untouched';
end $$;
-- One dispute per statement: after the decision the shop cannot dispute again to unblock Refill.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000064d', false);
do $$ begin
  begin perform settle.dispute_statement(current_setting('qapda.pr64')::uuid, 'Disputing again to keep Refill open');
    raise exception 'FAIL: second dispute accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm = 'This statement is already disputed', sqlerrm; end;
  raise notice 'ok: a statement can be disputed only once, so a shop cannot keep Refill open by disputing again';
end $$;
reset role;
