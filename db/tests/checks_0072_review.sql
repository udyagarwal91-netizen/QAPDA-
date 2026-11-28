-- Checks for migration 0072 (money review of 0071): a payment the sweep claimed but did not ask about (time budget) is
-- handed back and comes first again; a payment checked long ago is not touched; only the service role can do it.
reset role;
select set_config('request.jwt.claim.sub', '', false);

do $$ declare cap uuid; old uuid; n int; t timestamptz; begin
  update payments.payments set gateway_checked_at = now() where gateway = 'razorpay';   -- everything else: just checked
  -- Paid 30 minutes ago, last asked 45 minutes ago (before it was paid): first in the closed list.
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, gateway_payment_id, status, decided_at, fee_paise, gateway_checked_at)
    values ('10000000-0000-0000-0000-00000000000a', 'wallet', gen_random_uuid(), 50000, 'upi', 'razorpay', 'order_T72CAPTURED01', 'pay_T72CAPTURED01',
            'captured', now() - interval '30 minutes', 1000, now() - interval '45 minutes') returning id into cap;
  select count(*) into n from payments.closed_gateway_payments() c where c.id = cap;
  assert n = 1, 'claimed by the closed list';
  -- Claimed again at once: the 10-minute rule hides it (it looks asked).
  select count(*) into n from payments.closed_gateway_payments() c where c.id = cap;
  assert n = 0, 'a just-claimed payment is not handed out twice';
  -- The run ran out of time before asking: handed back, so it comes first again.
  assert payments.gateway_not_checked(array[cap]) = 1, 'handed back';
  select count(*) into n from payments.closed_gateway_payments() c where c.id = cap;
  assert n = 1, 'a payment handed back is claimed again on the next run';
  -- A payment asked about an hour ago (not by this run) is left as it is.
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, gateway_payment_id, status, decided_at, fee_paise, gateway_checked_at)
    values ('10000000-0000-0000-0000-00000000000a', 'wallet', gen_random_uuid(), 50000, 'upi', 'razorpay', 'order_T72CAPTURED02', 'pay_T72CAPTURED02',
            'captured', now() - interval '2 hours', 1000, now() - interval '1 hour') returning id into old;
  assert payments.gateway_not_checked(array[old]) = 0, 'an old check is not cleared';
  select gateway_checked_at into t from payments.payments where id = old;
  assert t is not null, 'still stamped';
  assert payments.gateway_not_checked(array[]::uuid[]) = 0 and payments.gateway_not_checked(null) = 0, 'nothing to hand back';
  update payments.payments set status = 'failed', decided_at = now() - interval '4 days', gateway_payment_id = null
   where gateway_order_id like 'order\_T72%';
  raise notice 'ok: payments the sweep did not reach are handed back and asked about first on the next run';
end $$;

set role authenticated;
do $$ begin
  begin perform payments.gateway_not_checked(array[gen_random_uuid()]); raise exception 'FAIL: user changed the sweep list';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
