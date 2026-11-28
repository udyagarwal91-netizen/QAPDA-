-- Checks for migration 0071 (money review of 0069-0070): a payment just paid or just closed is looked at before closed
-- payments asked about before, captured payments stay watched for 3 days, and a refund Razorpay failed stays failed.
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- V1: 40 cancelled checkouts already asked about after they closed must not hide a payment captured since its last check.
do $$ declare cap uuid; old uuid; n int; begin
  update payments.payments set gateway_checked_at = now() where gateway = 'razorpay';   -- everything else: just checked
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, status, decided_at, failure_reason, gateway_checked_at)
    select '10000000-0000-0000-0000-00000000000a', 'wallet', gen_random_uuid(), 50000, 'upi', 'razorpay', 'order_T71CLOSED' || lpad(g::text, 4, '0'),
           'failed', now() - interval '2 hours', 'test', now() - interval '1 hour'
      from generate_series(1, 40) g;
  -- Asked about by the open sweep 45 minutes ago, paid 30 minutes ago: never asked since it was paid.
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, gateway_payment_id, status, decided_at, fee_paise, gateway_checked_at)
    values ('10000000-0000-0000-0000-00000000000a', 'wallet', gen_random_uuid(), 50000, 'upi', 'razorpay', 'order_T71CAPTURED01', 'pay_T71CAPTURED01',
            'captured', now() - interval '30 minutes', 1000, now() - interval '45 minutes') returning id into cap;
  select count(*) into n from payments.closed_gateway_payments() c where c.id = cap;
  assert n = 1, 'a payment paid since its last check comes before 40 closed ones checked after they closed';
  -- Captured a day ago and last asked about 20 minutes ago: still in the 3-day watch.
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, gateway_payment_id, status, decided_at, fee_paise, gateway_checked_at)
    values ('10000000-0000-0000-0000-00000000000a', 'wallet', gen_random_uuid(), 50000, 'upi', 'razorpay', 'order_T71CAPTURED02', 'pay_T71CAPTURED02',
            'captured', now() - interval '1 day', 1000, now() - interval '20 minutes') returning id into old;
  update payments.payments set gateway_checked_at = now() where gateway_order_id like 'order\_T71CLOSED%';
  select count(*) into n from payments.closed_gateway_payments() c where c.id = old;
  assert n = 1, 'a payment captured a day ago is still watched for a second payment';
  update payments.payments set status = 'failed', decided_at = now() - interval '4 days', gateway_payment_id = null
   where gateway_order_id like 'order\_T71%';
  raise notice 'ok: the closed-payments sweep looks first at payments paid or closed since their last check, for 3 days';
end $$;

-- V4: a refund Razorpay itself failed is not turned back to 'sent' by a late "still pending" answer.
do $$ declare b uuid := (select id from payments.payments where gateway_order_id = 'order_T69BBBBBBBBBB'); f uuid; s text; begin
  f := payments.request_refund(b, 10000, 'test refund', 't71-1');
  perform payments.refund_result(f, 'rfnd_T71FAILED001', 'sent');
  perform payments.refund_result(f, 'rfnd_T71FAILED001', 'failed', 'refund.failed');
  perform payments.refund_result(f, 'rfnd_T71FAILED001', 'sent');
  select status into s from payments.refunds where id = f;
  assert s = 'failed', 'stays failed, got ' || s;
  delete from payments.refunds where id = f;
  raise notice 'ok: a refund Razorpay failed stays failed for staff';
end $$;

set role authenticated;
do $$ begin
  begin perform payments.closed_gateway_payments(); raise exception 'FAIL: user ran the sweep list';
  exception when insufficient_privilege then null; end;
  begin perform payments.refund_result(gen_random_uuid(), null, 'sent'); raise exception 'FAIL: user recorded a refund';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
