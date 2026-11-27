-- Checks for migration 0022: day-30 close and the weekly settlement. Builds on checks_0021: F holds OLDPIECE01
-- (received 31 days ago, first stock, brand rate ₹120).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform settle.run_day30(); raise exception 'FAIL: shop ran the day-30 close';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform settle.run_week(); raise exception 'FAIL: shop ran the settlement';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only QAPDA runs the day-30 close and the settlement';
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);   -- the scheduler runs without a login
do $$ declare fee0 bigint := ledger.balance('10000000-0000-0000-0000-00000000000f', 'franchisee_fee_held');
             br0 bigint := ledger.balance('10000000-0000-0000-0000-00000000000a', 'brand_payable'); r jsonb; begin
  r := settle.run_day30();     -- as the scheduler (no login)
  assert (r ->> 'pieces')::int >= 1, 'pieces closed: ' || r;
  assert (select status from inventory.pieces where serial = 'OLDPIECE01') = 'closed' and (select closed_at from inventory.pieces where serial = 'OLDPIECE01') is not null, 'piece closed, still on the shelf';
  assert ledger.balance('10000000-0000-0000-0000-00000000000f', 'franchisee_fee_held') <= fee0 - 12000, 'first stock paid from the fee';
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'brand_payable') - br0 = (r ->> 'brand_paise')::bigint, 'brand owed the brand rate';
  assert (settle.run_day30() ->> 'pieces')::int = 0, 'a second run closes nothing';
  assert (pos.gst_split(1, 0)) is not null;
  raise notice 'ok: day 30 closes each piece once; the brand is owed its rate, paid from the fee for first stock';
end $$;

-- Shop G: fee ₹10,000 paid; owes ₹50 freight → a due.
do $$ begin
  perform ledger.post_entry('franchisee_fee_paid', 'test-g-fee', now() - interval '1 day', null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 1000000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000f3', 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 1000000)));
  perform ledger.post_entry('reverse_freight', 'test-g-freight', now() - interval '1 day', null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000f3', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 5000),
    jsonb_build_object('org_id', null, 'account', 'qapda_logistics_recovery', 'side', 'credit', 'paise', 5000)));
end $$;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare r uuid; br bigint := (settle.my_balance('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint; s settle.statements; begin
  r := settle.run_week(now());
  select * into s from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-00000000000a';
  assert s.direction = 'payout' and s.amount_paise = br, 'brand A payout = its balance';
  select * into s from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-0000000000f3';
  assert s.direction = 'due' and s.amount_paise = 5000 and s.due_by > now() + interval '2 days', 'shop G owes ₹50 within 3 days';
  begin perform settle.mark_paid((select id from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-00000000000a'), ''); raise exception 'FAIL: payout without reference';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform settle.start_payout((select id from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-00000000000a'));   -- 0044: start before the bank transfer
  perform settle.mark_paid((select id from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-00000000000a'), 'UTR0000TEST1');
  begin perform settle.mark_paid((select id from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-00000000000a'), 'again'); raise exception 'FAIL: paid twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform settle.recover_due((select id from settle.statements where run_id = r and org_id = '10000000-0000-0000-0000-0000000000f3')); raise exception 'FAIL: recovered before the due date';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform set_config('qapda.run1', r::text, false);
  raise notice 'ok: weekly run makes a payout for the brand and a due for the shop; payouts are recorded once with a reference';
end $$;
reset role;
do $$ begin
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'brand_payable') = 0, 'brand paid out';
  raise notice 'ok: after the payout QAPDA owes the brand nothing';
end $$;

-- G pays its due through the (test) gateway.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ declare st uuid := (select id from settle.statements where run_id = current_setting('qapda.run1')::uuid and org_id = '10000000-0000-0000-0000-0000000000f3'); p jsonb; begin
  assert (settle.my_balance('10000000-0000-0000-0000-0000000000f3') ->> 'balance_paise')::bigint = -5000, 'G sees it owes ₹50';
  p := settle.pay_due(st, 'upi');
  perform payments.test_decide((p ->> 'id')::uuid, true);
  assert (select status from settle.statements where id = st) = 'collected', 'due collected';
  assert (settle.my_balance('10000000-0000-0000-0000-0000000000f3') ->> 'balance_paise')::bigint = 0, 'G back to zero';
  raise notice 'ok: the shop pays its due through the gateway and is back to zero';
end $$;
reset role;

-- Unpaid due past its date: recovered from the fee; refill blocked until then.
do $$ begin
  perform ledger.post_entry('reverse_freight', 'test-g-freight-2', now() - interval '1 hour', null, 'test', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000f3', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 3000),
    jsonb_build_object('org_id', null, 'account', 'qapda_logistics_recovery', 'side', 'credit', 'paise', 3000)));
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select set_config('qapda.run2', settle.run_week(now())::text, false);
reset role;
update settle.statements set due_by = now() - interval '1 minute' where run_id = current_setting('qapda.run2')::uuid and org_id = '10000000-0000-0000-0000-0000000000f3';
do $$ begin
  assert settle.refill_blocked('10000000-0000-0000-0000-0000000000f3'), 'refill blocked while overdue';
end $$;
set role authenticated;
do $$ declare st uuid := (select id from settle.statements where run_id = current_setting('qapda.run2')::uuid and org_id = '10000000-0000-0000-0000-0000000000f3'); begin
  assert settle.recover_due(st) = 3000, 'recovered ₹30';
  assert (select status from settle.statements where id = st) = 'recovered', 'recovered';
  raise notice 'ok: an overdue due is recovered from the fee';
end $$;
reset role;
do $$ begin
  assert ledger.balance('10000000-0000-0000-0000-0000000000f3', 'franchisee_fee_held') = 1000000 - 3000, 'fee reduced by ₹30';
  assert not settle.refill_blocked('10000000-0000-0000-0000-0000000000f3'), 'refill open again';
  raise notice 'ok: after recovery the fee is lower and refill opens again';
end $$;
-- Others see only their own statements.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  assert (select count(*) from settle.statements where org_id <> '10000000-0000-0000-0000-00000000000b') = 0, 'brand B sees only its own';
  begin perform settle.my_balance('10000000-0000-0000-0000-00000000000a'); raise exception 'FAIL: B saw A''s balance';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: each party sees only its own statements and balance';
end $$;
reset role;
