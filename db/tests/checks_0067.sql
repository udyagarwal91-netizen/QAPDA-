-- Checks for migration 0067 (decision 0042): Razorpay's real fee, automatic refunds of unmatched money, customer refunds
-- sent back through the gateway, refund bookkeeping, and who may call what.
reset role;
select set_config('request.jwt.claim.sub', '', false);

-- The fee: Razorpay's own when sane, else the configured rate.
do $$ begin
  assert payments.fee_for(50000, 1180) = 1180, 'real fee used';
  assert payments.fee_for(50000, null) = ((50000 * coalesce((payments.gateway() ->> 'fee_bps')::bigint, 200)) + 5000) / 10000, 'configured fee';
  assert payments.fee_for(50000, 50000) = payments.fee_for(50000, null), 'a fee as large as the payment is not trusted';
  assert payments.fee_for(50000, -1) = payments.fee_for(50000, null), 'a negative fee is not trusted';
  raise notice 'ok: QAPDA books Razorpay''s own fee for each payment; the configured rate only as a fall-back';
end $$;

-- A ₹500 wallet recharge paid through Razorpay: the real fee (₹11.80 incl. ₹1.80 GST) is booked once.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare r jsonb; begin
  r := engage.recharge('10000000-0000-0000-0000-00000000000a', 50000, 'upi');
  perform set_config('qapda.p67', r -> 'payment' ->> 'id', false);
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
update payments.payments set gateway = 'razorpay', gateway_order_id = 'order_T67AAAAAAAAAA' where id = current_setting('qapda.p67')::uuid;
do $$ declare p uuid := current_setting('qapda.p67')::uuid; w0 bigint := ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet'); begin
  assert payments.capture_gateway(p, 'pay_T67FIRST0001', 'order_T67AAAAAAAAAA', 50000, 1180, 180) = 'captured', 'captured';
  assert (select fee_paise from payments.payments where id = p) = 1180 and (select gateway_tax_paise from payments.payments where id = p) = 180, 'real fee and GST kept';
  assert (select sum(l.paise) from ledger.journal_lines l join ledger.journal_entries e on e.id = l.entry_id
           where e.idempotency_key = 'gw-fee:' || p and l.side = 'debit') = 1180, 'fee entry is Razorpay''s fee';
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet') = w0 + 50000, 'wallet credited in full';
  assert payments.capture_gateway(p, 'pay_T67FIRST0001', 'order_T67AAAAAAAAAA', 50000, 1180, 180) = 'already', 'retry';
  raise notice 'ok: a Razorpay payment books Razorpay''s real fee, with its GST kept apart for the accountant';
end $$;

-- A second payment on the same order is listed and refunded in full automatically (Q2).
do $$ declare p uuid := current_setting('qapda.p67')::uuid; u payments.unmatched; f payments.refunds; begin
  assert payments.capture_gateway(p, 'pay_T67SECOND001', 'order_T67AAAAAAAAAA', 50000, 1180, 180) = 'unmatched', 'second payment listed';
  select * into u from payments.unmatched where gateway_payment_id = 'pay_T67SECOND001';
  assert u.fee_paise = 1180, 'fee kept on the unmatched row';
  select * into f from payments.refunds where source_key = 'unmatched:' || u.id;
  assert f.status = 'queued' and f.amount_paise = 50000 and f.gateway_payment_id = 'pay_T67SECOND001', 'full refund queued: ' || coalesce(f.status, 'none');
  perform set_config('qapda.f67', f.id::text, false);
  perform set_config('qapda.u67', u.id::text, false);
  raise notice 'ok: money Razorpay took for an already-paid order is queued for a full refund automatically';
end $$;

-- Sending: the function takes queued refunds once; Razorpay's answer is recorded; 'processed' resolves the unmatched row
-- and books the fee Razorpay kept. Repeated answers change nothing.
do $$ declare f uuid := current_setting('qapda.f67')::uuid; n int; fee0 bigint; begin
  select count(*) into n from payments.refunds_to_send(50) r where r.id = f;
  assert n = 1, 'taken for sending';
  select count(*) into n from payments.refunds_to_send(50) r where r.id = f;
  assert n = 0, 'not taken twice while sending';
  perform payments.refund_result(f, 'rfnd_T67REFUND01', 'sent');
  begin perform payments.refund_result(f, 'rfnd_T67OTHER001', 'processed'); raise exception 'FAIL: a different Razorpay refund accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  select coalesce(sum(paise), 0) into fee0 from ledger.journal_lines l join ledger.journal_entries e on e.id = l.entry_id where e.idempotency_key = 'gw-fee-unmatched:' || current_setting('qapda.u67');
  assert fee0 = 0, 'no fee entry before processed';
  perform payments.refund_result(f, 'rfnd_T67REFUND01', 'processed');
  perform payments.refund_result(f, 'rfnd_T67REFUND01', 'processed');
  perform payments.refund_result(f, 'rfnd_T67REFUND01', 'failed', 'late webhook');
  assert (select status from payments.refunds where id = f) = 'processed', 'processed is final';
  assert (select resolved_at is not null from payments.unmatched where id = current_setting('qapda.u67')::uuid), 'unmatched resolved';
  assert (select sum(l.paise) from ledger.journal_lines l join ledger.journal_entries e on e.id = l.entry_id
           where e.idempotency_key = 'gw-fee-unmatched:' || current_setting('qapda.u67') and l.side = 'debit') = 1180, 'fee kept by Razorpay booked once';
  raise notice 'ok: refund answers are recorded once; the fee Razorpay keeps on refunded unmatched money is QAPDA''s cost';
end $$;

-- A refund can never exceed the payment; only a captured payment can be refunded.
do $$ declare p uuid := current_setting('qapda.p67')::uuid; begin
  perform payments.request_refund(p, 30000, 'test part refund', 't67-part-1');
  begin perform payments.request_refund(p, 30000, 'test part refund', 't67-part-2'); raise exception 'FAIL: refunds above the payment';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert payments.request_refund(p, 30000, 'test part refund', 't67-part-1') = (select id from payments.refunds where source_key = 't67-part-1'), 'same key, same refund';
  delete from payments.refunds where source_key = 't67-part-1';
  raise notice 'ok: refunds of one payment never add up to more than the payment';
end $$;

-- Customer refunds already booked in the ledger also go back through the gateway (test stand-in: processed at once).
do $$ begin
  assert not exists (select 1 from ledger.journal_entries e join b2c.orders o on 'b2c-refund:' || o.id = e.idempotency_key
                      where o.payment_id is not null and not exists (select 1 from payments.refunds f where f.source_key = e.idempotency_key)),
    'every booked online-order refund has a gateway refund';
  raise notice 'ok: every online order refund QAPDA books is also sent back to the customer''s payment';
end $$;

-- Who may call what: none of this is open to logged-in users; staff see refunds, a shop sees only its own.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform payments.refunds_to_send(1); raise exception 'FAIL: user sent refunds';
  exception when insufficient_privilege then null; end;
  begin perform payments.refund_result(current_setting('qapda.f67')::uuid, null, 'failed'); raise exception 'FAIL: user recorded a refund';
  exception when insufficient_privilege then null; end;
  begin perform payments.request_refund(current_setting('qapda.p67')::uuid, 100, 'x', 'x'); raise exception 'FAIL: user queued a refund';
  exception when insufficient_privilege then null; end;
  begin perform payments.capture_gateway(current_setting('qapda.p67')::uuid, 'pay_T67X0000001', 'order_T67AAAAAAAAAA', 50000, 0, 0); raise exception 'FAIL: user captured';
  exception when insufficient_privilege then null; end;
  assert not exists (select 1 from payments.refunds where org_id = '10000000-0000-0000-0000-00000000000a'), 'a shop does not see a brand''s refunds';
  raise notice 'ok: only the server sends and records refunds; each party sees only its own';
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
