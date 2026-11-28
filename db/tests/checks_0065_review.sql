-- Checks for migration 0065: capture under one lock; a retry answers "already"; money for a closed payment or a second
-- payment on a paid order is listed for staff and posts nothing.
reset role;
do $$ declare r uuid; p uuid; q uuid; n int; begin
  insert into engage.recharges (org_id, amount_paise) values ('10000000-0000-0000-0000-00000000000f', 60000) returning id into r;
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id)
    values ('10000000-0000-0000-0000-00000000000f', 'wallet', r, 60000, 'upi', 'razorpay', 'order_T65paid0001') returning id into p;
  update engage.recharges set payment_id = p where id = r;
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id)
    values ('10000000-0000-0000-0000-00000000000f', 'wallet', gen_random_uuid(), 60000, 'upi', 'razorpay', 'order_T65void0001') returning id into q;
  perform payments.void_if_open(q, 'Order cancelled');

  -- wrong amount / wrong order / bad id are refused before anything happens
  begin perform payments.capture_gateway(p, 'pay_T65first01', 'order_T65paid0001', 59999); raise exception 'FAIL: wrong amount';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform payments.capture_gateway(p, 'pay_T65first01', 'order_T65void0001', 60000); raise exception 'FAIL: wrong order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform payments.capture_gateway(p, 'x''; drop', 'order_T65paid0001', 60000); raise exception 'FAIL: bad payment id';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;

  assert payments.capture_gateway(p, 'pay_T65first01', 'order_T65paid0001', 60000) = 'captured', 'first capture records the money';
  assert payments.capture_gateway(p, 'pay_T65first01', 'order_T65paid0001', 60000) = 'already', 'a retry is answered as paid';
  select count(*) into n from ledger.journal_entries where idempotency_key in ('wallet:' || r, 'gw-fee:' || p);
  assert n = 2, 'the recharge and its gateway fee are posted once each, got ' || n;

  assert payments.capture_gateway(p, 'pay_T65second1', 'order_T65paid0001', 60000) = 'unmatched', 'second payment on a paid order';
  assert payments.capture_gateway(q, 'pay_T65late001', 'order_T65void0001', 60000) = 'unmatched', 'payment after cancel';
  assert payments.capture_gateway(q, 'pay_T65late001', 'order_T65void0001', 60000) = 'unmatched', 'repeat of the late payment';
  select count(*) into n from payments.unmatched where payment in (p, q);
  assert n = 2, 'each unmatched Razorpay payment is listed once, got ' || n;
  assert (select status from payments.payments where id = q) = 'failed', 'a closed payment stays closed';
  assert (select gateway_payment_id from payments.payments where id = p) = 'pay_T65first01', 'the first payment stays recorded';
  select count(*) into n from ledger.journal_entries where idempotency_key in ('wallet:' || r, 'gw-fee:' || p, 'gw-fee:' || q);
  assert n = 2, 'unmatched money posts nothing, got ' || n;

  assert not has_function_privilege('authenticated', 'payments.capture_gateway(uuid, text, text, bigint)', 'execute'), 'apps cannot capture';
  assert not has_function_privilege('anon', 'payments.capture_gateway(uuid, text, text, bigint)', 'execute'), 'public cannot capture';
  assert not has_table_privilege('authenticated', 'payments.unmatched', 'insert'), 'apps cannot add unmatched rows';
  assert not has_table_privilege('anon', 'payments.unmatched', 'select'), 'public cannot read unmatched rows';
  raise notice 'ok: Razorpay money is recorded once under a lock; money for a closed or already-paid payment is listed for staff';
end $$;

-- An app user who is not QAPDA staff sees no unmatched rows.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from payments.unmatched) = 0, 'a shop owner cannot see the unmatched list';
  raise notice 'ok: only QAPDA staff see unmatched Razorpay payments';
end $$;
reset role;
