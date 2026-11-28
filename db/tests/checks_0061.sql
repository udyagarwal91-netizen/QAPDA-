-- Checks for migration 0061 (money review of 0060): statement lines tie to the amount; reconciliation without false
-- alarms on a retried due payment, and with an amount check.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000006b', '919000000461');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000006b', 'franchisee', 'Shop P61', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000006b', '10000000-0000-0000-0000-00000000006b', 'franchisee_owner');
do $$ declare r1 uuid := gen_random_uuid(); r2 uuid := gen_random_uuid(); s1 uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); begin
  -- Week 1: ₹3,000 sale, statement A ₹3,000 (still open). Week 2: ₹2,000 more, statement B ₹2,000.
  perform ledger.post_entry('online_sale', 't61-sale1', now() - interval '3 hours', null, 'Sale 1 (test)', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', 300000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000006b', 'account', 'franchisee_payable', 'side', 'credit', 'paise', 300000)));
  insert into settle.runs (id, cutoff, created_at) values (r1, now() - interval '2 hours', now() - interval '2 hours');
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction) values (s1, r1, '10000000-0000-0000-0000-00000000006b', 'franchisee', 300000, 'payout');
  perform ledger.post_entry('online_sale', 't61-sale2', now() - interval '1 hour', null, 'Sale 2 (test)', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', 200000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000006b', 'account', 'franchisee_payable', 'side', 'credit', 'paise', 200000)));
  insert into settle.runs (id, cutoff, created_at) values (r2, now(), now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction) values (s2, r2, '10000000-0000-0000-0000-00000000006b', 'franchisee', 200000, 'payout');
  perform set_config('qapda.st61', s2::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000006b', false);
do $$ declare l jsonb := settle.statement_lines(current_setting('qapda.st61')::uuid); sum_lines bigint; begin
  select coalesce(sum((x ->> 'paise')::bigint), 0) into sum_lines from jsonb_array_elements(l -> 'lines') x;
  assert (l ->> 'opening_paise')::bigint = 300000 and (l ->> 'closing_paise')::bigint = 500000, l::text;
  assert (l ->> 'opening_paise')::bigint + sum_lines = (l ->> 'closing_paise')::bigint, 'FAIL: lines do not tie opening to closing ' || l::text;
  assert (l ->> 'closing_paise')::bigint - (l ->> 'on_earlier_statements_paise')::bigint = (l ->> 'amount_paise')::bigint, 'FAIL: statement does not tie ' || l::text;
  raise notice 'ok: a statement shows its opening and closing balance and its lines add up to it';
end $$;
-- A due paid on the second try: the first attempt (voided) is not a mismatch; an entry for the wrong amount is.
reset role;
do $$ declare st uuid := gen_random_uuid(); run uuid := gen_random_uuid(); begin
  insert into settle.runs (id, cutoff, created_at) values (run, now(), now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction, due_by) values (st, run, '10000000-0000-0000-0000-00000000006b', 'franchisee', 40000, 'due', now() + interval '3 days');
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, status, decided_at)
    values ('10000000-0000-0000-0000-00000000006b', 'due', st, 40000, 'upi', 'mock', 't61-try1', 'failed', now());
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, status, fee_paise, decided_at)
    values ('10000000-0000-0000-0000-00000000006b', 'due', st, 40000, 'upi', 'mock', 't61-try2', 'captured', 800, now());
  perform ledger.post_entry('due_collected', 'due:' || st, now(), null, 'Due paid by the shop (test)', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 40000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000006b', 'account', 'franchisee_payable', 'side', 'credit', 'paise', 40000)));
  -- A wallet recharge of ₹500 whose entry recorded only ₹400.
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, status, fee_paise, decided_at)
    values ('10000000-0000-0000-0000-00000000006b', 'wallet', st, 50000, 'upi', 'mock', 't61-short', 'captured', 1000, now());
  perform ledger.post_entry('wallet_recharge', 'wallet:' || st, now(), null, 'Wallet recharge (test)', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 40000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000006b', 'account', 'wallet', 'side', 'credit', 'paise', 40000)));
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare r jsonb := settle.reconciliation((now() at time zone 'Asia/Kolkata')::date);
  try1 uuid; short uuid; begin
  select id into try1 from payments.payments where gateway_order_id = 't61-try1';
  select id into short from payments.payments where gateway_order_id = 't61-short';
  assert not exists (select 1 from jsonb_array_elements(r -> 'mismatches') x where (x ->> 'payment')::uuid = try1), 'FAIL: R1 retried due flagged ' || r::text;
  assert exists (select 1 from jsonb_array_elements(r -> 'mismatches') x where (x ->> 'payment')::uuid = short
                   and x ->> 'problem' = 'ledger entry amount differs from the payment'), 'FAIL: R2 short entry not flagged ' || r::text;
  raise notice 'ok: reconciliation ignores a replaced payment attempt and flags an entry for the wrong amount';
end $$;
reset role;
delete from payments.payments where gateway_order_id like 't61-%';
