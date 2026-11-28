-- Checks for migration 0060: statement lines, 7-day dispute window with a hold, daily reconciliation.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000006a', '919000000460');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000006a', 'franchisee', 'Shop P60', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000006a', '10000000-0000-0000-0000-00000000006a', 'franchisee_owner');
do $$ declare run uuid := gen_random_uuid(); st uuid := gen_random_uuid(); begin
  perform ledger.post_entry('online_sale', 't60-sale', now() - interval '1 hour', null, 'Online sale (test)', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', 50000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000006a', 'account', 'franchisee_payable', 'side', 'credit', 'paise', 50000)));
  insert into settle.runs (id, cutoff, created_at) values (run, now(), now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction) values (st, run, '10000000-0000-0000-0000-00000000006a', 'franchisee', 50000, 'payout');
  perform set_config('qapda.st60', st::text, false);
  perform set_config('qapda.run60', run::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000006a', false);
do $$ declare l jsonb := settle.statement_lines(current_setting('qapda.st60')::uuid); begin
  assert exists (select 1 from jsonb_array_elements(l -> 'lines') x where x ->> 'note' = 'Online sale (test)' and (x ->> 'paise')::bigint = 50000), l::text;
  perform settle.dispute_statement(current_setting('qapda.st60')::uuid, 'Order 123 was returned, should not be paid');
  begin perform settle.dispute_statement(current_setting('qapda.st60')::uuid, 'again please'); raise exception 'FAIL: disputed twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: the shop sees its statement line by line and disputes it within 7 days';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform settle.statement_lines(current_setting('qapda.st60')::uuid); raise exception 'FAIL: another shop read the statement';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  begin perform settle.start_payout(current_setting('qapda.st60')::uuid); raise exception 'FAIL: paid a disputed statement';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%disputed%', sqlerrm; end;
  perform settle.decide_dispute(current_setting('qapda.st60')::uuid, 'Checked the scan log: order 123 was kept; pay as stated');
  perform settle.start_payout(current_setting('qapda.st60')::uuid);
  raise notice 'ok: a disputed statement is held until QAPDA decides; then it can be paid';
end $$;
-- The window closes after 7 days.
reset role;
update settle.runs set created_at = now() - interval '8 days' where id = current_setting('qapda.run60')::uuid;
delete from settle.disputes where statement_id = current_setting('qapda.st60')::uuid;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000006a', false);
do $$ begin
  begin perform settle.dispute_statement(current_setting('qapda.st60')::uuid, 'Too late to dispute'); raise exception 'FAIL: disputed after 7 days';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: after 7 days a statement is locked';
end $$;
-- Reconciliation flags a captured payment without its ledger entry.
reset role;
insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, status, fee_paise, decided_at)
  values ('10000000-0000-0000-0000-00000000006a', 'refill', gen_random_uuid(), 12300, 'upi', 'mock', 't60-orphan', 'captured', 246, now());
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare r jsonb := settle.reconciliation((now() at time zone 'Asia/Kolkata')::date); begin
  assert exists (select 1 from jsonb_array_elements(r -> 'mismatches') x where (x ->> 'amount_paise')::bigint = 12300 and x ->> 'problem' = 'captured but no ledger entry'), r::text;
  raise notice 'ok: daily reconciliation flags a captured payment with no ledger entry';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000006a', false);
do $$ begin
  begin perform settle.reconciliation(current_date); raise exception 'FAIL: shop ran reconciliation';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
reset role;
delete from payments.payments where gateway_order_id = 't60-orphan';
