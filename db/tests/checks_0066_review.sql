-- Checks for migration 0066: money Razorpay took is never lost when recording it fails; missing inputs are refused;
-- QAPDA staff can read the unmatched list. (The lock clash with a cancel needs two sessions; it was reproduced by hand
-- in the review, see docs/reviews/money-review-pr2.md "Review of 0065", S1.)
reset role;
do $$ declare p uuid; n int; begin
  -- A wallet payment whose recharge does not exist: the owner refuses the money, so recording fails.
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id)
    values ('10000000-0000-0000-0000-00000000000f', 'wallet', gen_random_uuid(), 45000, 'upi', 'razorpay', 'order_T66bad00001') returning id into p;

  -- missing inputs are refused before anything happens
  begin perform payments.capture_gateway(p, 'pay_T66bad0001', null, 45000); raise exception 'FAIL: null order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform payments.capture_gateway(p, 'pay_T66bad0001', 'order_T66bad00001', null); raise exception 'FAIL: null amount';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform payments.capture_gateway(p, null, 'order_T66bad00001', 45000); raise exception 'FAIL: null payment id';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select status from payments.payments where id = p) = 'created', 'refused inputs change nothing';

  assert payments.capture_gateway(p, 'pay_T66bad0001', 'order_T66bad00001', 45000) = 'unmatched', 'money the owner refuses is listed';
  assert (select status from payments.payments where id = p) = 'created', 'the payment is not marked paid';
  select count(*) into n from payments.unmatched where gateway_payment_id = 'pay_T66bad0001' and reason like 'Paid but could not be recorded:%';
  assert n = 1, 'listed once with the reason, got ' || n;
  select count(*) into n from ledger.journal_entries where idempotency_key in ('wallet:' || (select ref_id from payments.payments where id = p), 'gw-fee:' || p);
  assert n = 0, 'nothing is posted for listed money, got ' || n;

  -- A retry never records money that is already with staff, and never lists it twice.
  assert payments.capture_gateway(p, 'pay_T66bad0001', 'order_T66bad00001', 45000) = 'unmatched', 'retry stays with staff';
  select count(*) into n from payments.unmatched where gateway_payment_id = 'pay_T66bad0001';
  assert n = 1, 'still one row, got ' || n;
  assert (select status from payments.payments where id = p) = 'created', 'still not marked paid';
  raise notice 'ok: Razorpay money that cannot be recorded is listed for staff, never lost, never posted';
end $$;

-- QAPDA staff (c1, QAPDA admin from checks.sql) can read the list; a shop owner cannot.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);   -- staff sign in with the second factor
do $$ begin
  assert (select count(*) from payments.unmatched) >= 1, 'QAPDA staff see the unmatched list';
  raise notice 'ok: QAPDA staff read unmatched Razorpay payments';
end $$;
select set_config('request.jwt.claims', '', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from payments.unmatched) = 0, 'a shop owner cannot see the unmatched list';
end $$;
reset role;
