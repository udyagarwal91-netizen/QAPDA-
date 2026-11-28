-- Checks for migration 0069 (money review of 0067-0068): the sweep rotates through open payments, Razorpay-failed
-- refunds are left for staff, refunds stay capped at the payment, and unmatched money always books the fee it lost.
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- Two ₹500 wallet recharges started through Razorpay and never finished (abandoned checkouts).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare a jsonb; b jsonb; begin
  a := engage.recharge('10000000-0000-0000-0000-00000000000a', 50000, 'upi');
  b := engage.recharge('10000000-0000-0000-0000-00000000000a', 50000, 'upi');
  perform set_config('qapda.p69a', a -> 'payment' ->> 'id', false);
  perform set_config('qapda.p69b', b -> 'payment' ->> 'id', false);
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
update payments.payments set gateway = 'razorpay', gateway_order_id = 'order_T69AAAAAAAAAA', created_at = now() - interval '2 hours' where id = current_setting('qapda.p69a')::uuid;
update payments.payments set gateway = 'razorpay', gateway_order_id = 'order_T69BBBBBBBBBB', created_at = now() - interval '1 hour' where id = current_setting('qapda.p69b')::uuid;

-- U2: 60 older abandoned checkouts, already asked about by earlier sweeps, must not hide a newer payment never asked about.
do $$ declare a uuid := current_setting('qapda.p69a')::uuid; b uuid := current_setting('qapda.p69b')::uuid; n int; begin
  insert into payments.payments
    select (jsonb_populate_record(null::payments.payments, to_jsonb(p) || jsonb_build_object('id', gen_random_uuid(),
            'gateway_order_id', 'order_T69FILL' || lpad(g::text, 6, '0'), 'created_at', now() - interval '2 days'))).*
      from payments.payments p, generate_series(1, 60) g where p.id = a;
  update payments.payments set gateway_checked_at = now() - interval '5 minutes'
   where gateway = 'razorpay' and status = 'created' and id <> b;
  select count(*) into n from payments.open_gateway_payments() o where o.id = b;
  assert n = 1, 'a payment never asked about is checked even behind 60 older ones';
  assert (select gateway_checked_at > now() - interval '1 minute' from payments.payments where id = b), 'marked as checked';
  select count(*) into n from payments.open_gateway_payments() o where o.id = b;
  assert n = 0, 'the next run moves on to the ones checked longest ago';
  update payments.payments set status = 'failed' where gateway_order_id like 'order\_T69FILL%';
  raise notice 'ok: the 15-minute sweep rotates through every open Razorpay payment, longest unchecked first';
end $$;

-- Record b, then try refunds on it.
do $$ declare b uuid := current_setting('qapda.p69b')::uuid; f1 uuid; f2 uuid; n int; begin
  assert payments.capture_gateway(b, 'pay_T69PAID00001', 'order_T69BBBBBBBBBB', 50000, 1180, 180) = 'captured', 'captured';
  f1 := payments.request_refund(b, 30000, 'test refund', 't69-1');
  -- U5: a failed refund still counts (it can be retried), so a second one cannot take the total above the payment.
  perform payments.refund_result(f1, null, 'failed', 'Razorpay refused');
  begin perform payments.request_refund(b, 30000, 'test refund', 't69-2'); raise exception 'FAIL: failed refund not counted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  -- U4: refused by Razorpay (no Razorpay refund) → retried after 30 minutes; created at Razorpay and then failed → staff.
  update payments.refunds set updated_at = now() - interval '1 hour' where id = f1;
  select count(*) into n from payments.refunds_to_send(50) r where r.id = f1;
  assert n = 1, 'a refusal is retried';
  perform payments.refund_result(f1, 'rfnd_T69FAILED01', 'failed', 'refund.failed');
  update payments.refunds set updated_at = now() - interval '1 hour' where id = f1;
  select count(*) into n from payments.refunds_to_send(50) r where r.id = f1;
  assert n = 0, 'a refund Razorpay failed is not re-sent; staff handle it';
  delete from payments.refunds where id = f1;
  raise notice 'ok: refunds stay capped at the payment, and a refund Razorpay itself failed is left for staff';
end $$;

-- U6: unmatched money with no Razorpay fee still books the fee Razorpay kept (configured rate) when its refund is processed.
do $$ declare b uuid := current_setting('qapda.p69b')::uuid; u payments.unmatched; f payments.refunds; booked bigint; begin
  assert payments.capture_gateway(b, 'pay_T69SECOND01', 'order_T69BBBBBBBBBB', 50000, null, null) = 'unmatched', 'listed';
  select * into u from payments.unmatched where gateway_payment_id = 'pay_T69SECOND01';
  assert u.fee_paise is null, 'no fee from Razorpay';
  select * into f from payments.refunds where unmatched_id = u.id;
  assert f.status = 'queued' and f.amount_paise = 50000, 'full refund queued';
  perform payments.refund_result(f.id, 'rfnd_T69REFUND01', 'processed');
  select sum(l.paise) into booked from ledger.journal_lines l join ledger.journal_entries e on e.id = l.entry_id
   where e.idempotency_key = 'gw-fee-unmatched:' || u.id and l.side = 'debit';
  assert booked = payments.fee_for(50000, null), 'configured fee booked: ' || coalesce(booked::text, 'none');
  raise notice 'ok: unmatched money refunded without a Razorpay fee books the configured fee as QAPDA''s cost';
end $$;

-- U6: every unmatched row still open has its automatic refund queued (rows from before 0067 included).
do $$ begin
  assert not exists (select 1 from payments.unmatched u where u.resolved_at is null
                      and not exists (select 1 from payments.refunds f where f.unmatched_id = u.id)), 'an open unmatched row has no refund';
  raise notice 'ok: every unmatched payment is queued for its full refund';
end $$;

-- Still server-only.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform payments.open_gateway_payments(); raise exception 'FAIL: user ran the sweep query';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: only the server can run the sweep queries';
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- 0070 (U8): recently closed and just-captured Razorpay payments are offered to the sweep, rotating, server only.
reset role;
do $$ declare p uuid; n int; begin
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, status, decided_at, failure_reason)
    values ('10000000-0000-0000-0000-00000000000a', 'wallet', gen_random_uuid(), 50000, 'upi', 'razorpay', 'order_T70CLOSED001', 'failed', now() - interval '1 hour', 'test') returning id into p;
  select count(*) into n from payments.closed_gateway_payments() c where c.id = p;
  assert n = 1, 'closed payment offered';
  select count(*) into n from payments.closed_gateway_payments() c where c.id = p;
  assert n = 0, 'not offered again within 10 minutes';
  update payments.payments set decided_at = now() - interval '4 days', gateway_checked_at = null where id = p;
  select count(*) into n from payments.closed_gateway_payments() c where c.id = p;
  assert n = 0, 'older than 3 days: not offered';
  raise notice 'ok: the sweep checks recently closed Razorpay payments for money paid late, in rotation';
end $$;
set role authenticated;
do $$ begin
  begin perform payments.closed_gateway_payments(); raise exception 'FAIL: user ran the sweep list';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
