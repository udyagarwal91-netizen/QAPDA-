-- 0069 Fixes from the money review of 0067-0068 (docs/reviews/money-review-pr2.md, "Review of 0067-0068"). Additive.
-- No new business rule: decision 0042 as written. MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8).
--   U2  the sweep looked only at the 50 oldest open Razorpay payments of the last 3 days. Abandoned checkouts stay open,
--       so once there were 50 of them a paid-but-unrecorded payment was not looked at for up to 3 days. Now it rotates:
--       the payments checked longest ago (or never) come first.
--   U4  a refund Razorpay itself failed (refund.failed: its refund exists and is final) was "retried" every 30 minutes,
--       found the same failed refund and recorded it again. It is now left for staff (shown in Admin -> Reconciliation).
--   U5  refunds of one payment are capped at the payment counting every refund that may still be sent, including a
--       failed one that is retried later.
--   U6  unmatched money listed before 0067 had no refund queued (Q2: refunded in full automatically), and unmatched money
--       without a Razorpay fee booked no fee when refunded. Old rows are queued now; a missing fee uses the configured rate.

-- U2 ------------------------------------------------------------------------------------------------------------------
alter table payments.payments add column gateway_checked_at timestamptz;   -- last time the sweep asked Razorpay about it

create or replace function payments.open_gateway_payments() returns table (id uuid, gateway_order_id text, amount_paise bigint)
language plpgsql volatile security definer set search_path = '' as $$
begin
  return query update payments.payments p set gateway_checked_at = now()
    where p.id in (select q.id from payments.payments q
                    where q.gateway = 'razorpay' and q.status = 'created' and q.gateway_order_id like 'order\_%' and q.gateway_order_id not like 'order\_pending\_%'
                      and q.created_at < now() - interval '15 minutes' and q.created_at > now() - interval '3 days'
                    order by q.gateway_checked_at nulls first, q.created_at limit 50 for update skip locked)
    returning p.id, p.gateway_order_id, p.amount_paise;
end $$;

-- U4 ------------------------------------------------------------------------------------------------------------------
create or replace function payments.refunds_to_send(max_rows int default 20) returns setof payments.refunds
language plpgsql security definer set search_path = '' as $$
begin
  -- 'sending' older than 10 minutes: the function died mid-send. It is looked up at Razorpay before any resend.
  -- 'failed' is retried only when Razorpay refused to create the refund (no Razorpay refund id). A refund Razorpay created
  -- and then failed is final at Razorpay; staff handle it.
  return query update payments.refunds set status = 'sending', attempts = attempts + 1, updated_at = now()
    where id in (select id from payments.refunds
                  where gateway_payment_id is not null
                    and (status = 'queued'
                         or status = 'failed' and gateway_refund_id is null and attempts < 5 and updated_at < now() - interval '30 minutes'
                         or status = 'sending' and updated_at < now() - interval '10 minutes')
                  order by created_at limit greatest(1, least(max_rows, 50)) for update skip locked)
    returning *;
end $$;

-- U5 ------------------------------------------------------------------------------------------------------------------
create or replace function payments.request_refund(payment uuid, amount bigint, why text, key text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare p payments.payments; r uuid; already bigint;
begin
  if amount is null or amount <= 0 then return null; end if;
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status <> 'captured' then raise exception 'Only a captured payment can be refunded (this one is %)', p.status; end if;
  select id into r from payments.refunds where source_key = key;
  if r is not null then return r; end if;
  -- Every refund of this Razorpay payment that went back or may still go back (a failed one can be retried).
  select coalesce(sum(amount_paise), 0) into already from payments.refunds
   where refunds.payment = request_refund.payment and refunds.unmatched_id is null;   -- unmatched money is a different Razorpay payment
  if already + amount > p.amount_paise then raise exception 'Refunds would exceed the payment'; end if;
  insert into payments.refunds (org_id, payment, amount_paise, reason, source_key, gateway_payment_id, status)
    values (p.org_id, payment, amount, why, key, p.gateway_payment_id, case when p.gateway = 'razorpay' then 'queued' else 'processed' end)
    returning id into r;
  return r;
end $$;

-- U6 ------------------------------------------------------------------------------------------------------------------
create or replace function payments.refund_result(refund uuid, gateway_refund text, result text, err text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare f payments.refunds; u payments.unmatched; fee bigint;
begin
  if result not in ('sent', 'processed', 'failed') then raise exception 'Bad refund result'; end if;
  select * into f from payments.refunds where id = refund for update;
  if f.id is null then raise exception 'Refund not found'; end if;
  if f.status = 'processed' then return; end if;                       -- final; repeated webhooks change nothing
  if gateway_refund is not null and gateway_refund !~ '^rfnd_[A-Za-z0-9]{6,40}$' then raise exception 'Bad Razorpay refund id'; end if;
  if f.gateway_refund_id is not null and gateway_refund is not null and f.gateway_refund_id <> gateway_refund then
    raise exception 'This refund already has a different Razorpay refund';
  end if;
  update payments.refunds set status = result, gateway_refund_id = coalesce(gateway_refund, gateway_refund_id),
         last_error = case when result = 'failed' then left(coalesce(err, 'Failed'), 500) end, updated_at = now() where id = refund;
  if result = 'processed' and f.unmatched_id is not null then
    select * into u from payments.unmatched where id = f.unmatched_id for update;
    update payments.unmatched set resolved_at = now(), resolution = 'Refunded in full automatically (' || coalesce(gateway_refund, f.gateway_refund_id, '') || ')'
      where id = u.id and resolved_at is null;
    -- Razorpay keeps its fee on a refunded payment. Its own figure when it gave one, otherwise the configured rate (0042 §1).
    fee := coalesce(u.fee_paise, payments.fee_for(u.amount_paise, null));
    if fee > 0 then
      perform ledger.post_entry('gateway_fee', 'gw-fee-unmatched:' || u.id, now(), null, 'Gateway fee kept on refunded unmatched payment', jsonb_build_array(
        jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'debit', 'paise', fee),
        jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', fee)));
    end if;
  end if;
end $$;

-- Unmatched money listed before 0067 (0065/0066) and not yet resolved: queued for its full refund now (Q2). Razorpay
-- refuses a refund above what is left on the payment, so money staff already refunded by hand cannot go back twice.
insert into payments.refunds (org_id, payment, amount_paise, reason, source_key, unmatched_id, gateway_payment_id)
  select u.org_id, u.payment, u.amount_paise, 'Automatic refund: ' || u.reason, 'unmatched:' || u.id, u.id, u.gateway_payment_id
    from payments.unmatched u
   where u.resolved_at is null
  on conflict (source_key) do nothing;

revoke execute on function payments.open_gateway_payments(), payments.refunds_to_send(int), payments.request_refund(uuid, bigint, text, text),
  payments.refund_result(uuid, text, text, text) from public, anon, authenticated;
grant execute on function payments.open_gateway_payments(), payments.refunds_to_send(int), payments.request_refund(uuid, bigint, text, text),
  payments.refund_result(uuid, text, text, text) to service_role;
