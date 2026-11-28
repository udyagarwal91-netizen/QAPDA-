-- 0067 Razorpay: the real gateway fee, automatic refunds, missed-payment sweep. Decision 0042 (Param, 28 Nov 2026:
-- "Q1 yes, Q2 auto, Q3 yes"). Additive. MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8).
--
-- Q1  The fee QAPDA books on a Razorpay payment is Razorpay's own fee for that payment (its `fee`, which includes GST on
--     the fee), not the flat configured rate. The GST part (`tax`) is kept on the payment so QAPDA's accountant can claim
--     it as input credit later; the whole fee is booked as QAPDA's cost now (decision 0027: QAPDA pays every gateway fee).
--     The test stand-in and any payment without a Razorpay fee still use the configured rate.
-- Q2  Money Razorpay took that QAPDA cannot record (payments.unmatched: order already cancelled or already paid) is
--     refunded in full automatically. Customer refunds QAPDA already books (online order cancelled, Try and Buy at the
--     door, customer return) now also send the money back through Razorpay. Refill and due money that goes back to a shop
--     stays on the shop's balance as before (no change).
--     Razorpay keeps its fee on a refunded payment. For a customer payment that fee is already QAPDA's cost. For unmatched
--     money nothing was booked, so when its refund is processed the fee Razorpay kept is booked as QAPDA's cost.
-- Q3  (In the Razorpay function, not here.) Production refuses Razorpay test keys; QA refuses live keys.

alter table payments.payments add column gateway_tax_paise bigint check (gateway_tax_paise >= 0);   -- GST inside fee_paise
alter table payments.unmatched add column fee_paise bigint check (fee_paise >= 0);                  -- Razorpay's fee on it

-- The fee for a payment: Razorpay's own when it is sane, otherwise the configured rate.
create or replace function payments.fee_for(amount bigint, gateway_fee bigint) returns bigint
language sql stable security definer set search_path = '' as $$
  select case when gateway_fee is not null and gateway_fee >= 0 and gateway_fee < amount then gateway_fee
              else ((amount * coalesce((payments.gateway() ->> 'fee_bps')::bigint, 200)) + 5000) / 10000 end
$$;

-- payments.capture with a given fee (the body of 0035's payments.capture). payments.capture keeps working unchanged.
create or replace function payments.capture_with_fee(payment uuid, gateway_payment text, fee bigint, tax bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status = 'captured' then return; end if;
  if p.status <> 'created' then raise exception 'This payment already %', p.status; end if;
  if fee is null or fee < 0 or fee >= p.amount_paise then raise exception 'Bad gateway fee'; end if;
  update payments.payments set status = 'captured', gateway_payment_id = gateway_payment, fee_paise = fee,
         gateway_tax_paise = case when tax between 0 and fee then tax end, decided_at = now() where id = payment;
  if p.purpose = 'pos_sale' then perform pos.payment_captured(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'refill' then perform orders.refill_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'due' then perform settle.due_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'b2c_order' then perform b2c.order_paid(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'wallet' then perform engage.recharge_paid(p.ref_id, payment, p.amount_paise);
  end if;
  if p.purpose in ('refill', 'due', 'wallet') and fee > 0 then
    perform ledger.post_entry('gateway_fee', 'gw-fee:' || payment, now(), null, 'Gateway fee', jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'debit', 'paise', fee),
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', fee)));
  end if;
end $$;

create or replace function payments.capture(payment uuid, gateway_payment text) returns void
language plpgsql security definer set search_path = '' as $$
declare amt bigint;
begin
  select amount_paise into amt from payments.payments where id = payment;
  if amt is null then raise exception 'Payment not found'; end if;
  perform payments.capture_with_fee(payment, gateway_payment, payments.fee_for(amt, null), null);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Refunds through the gateway. One row per refund; the Razorpay function sends queued ones and records the answer.
create table payments.refunds (
  id                  uuid primary key default gen_random_uuid(),
  org_id              uuid not null references identity.organisations(id),
  payment             uuid not null references payments.payments(id),
  amount_paise        bigint not null check (amount_paise > 0),
  reason              text not null,
  source_key          text not null unique,          -- e.g. 'b2c-refund:<order>', 'unmatched:<id>': never queued twice
  unmatched_id        uuid references payments.unmatched(id),
  gateway_payment_id  text,                          -- the Razorpay payment to refund (null for the test stand-in)
  status              text not null default 'queued' check (status in ('queued', 'sending', 'sent', 'processed', 'failed')),
  gateway_refund_id   text unique,
  attempts            int not null default 0,
  last_error          text,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);
create index refunds_open on payments.refunds (status) where status in ('queued', 'sending', 'sent', 'failed');
alter table payments.refunds enable row level security;
create policy refunds_visible on payments.refunds for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
revoke all on payments.refunds from public, anon, authenticated;
grant select on payments.refunds to authenticated;
grant all on payments.refunds to service_role;

-- Queue a refund of a captured payment (called by the module that booked the refund). Test stand-in payments are marked
-- processed at once. Refunds of one payment can never add up to more than the payment.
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
  select coalesce(sum(amount_paise), 0) into already from payments.refunds
   where refunds.payment = request_refund.payment and refunds.unmatched_id is null and status <> 'failed';   -- unmatched money is a different Razorpay payment
  if already + amount > p.amount_paise then raise exception 'Refunds would exceed the payment'; end if;
  insert into payments.refunds (org_id, payment, amount_paise, reason, source_key, gateway_payment_id, status)
    values (p.org_id, payment, amount, why, key, p.gateway_payment_id, case when p.gateway = 'razorpay' then 'queued' else 'processed' end)
    returning id into r;
  return r;
end $$;

-- Q2: unmatched money is refunded in full, automatically.
create or replace function payments.unmatched_refund() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into payments.refunds (org_id, payment, amount_paise, reason, source_key, unmatched_id, gateway_payment_id)
    values (new.org_id, new.payment, new.amount_paise, 'Automatic refund: ' || new.reason, 'unmatched:' || new.id, new.id, new.gateway_payment_id)
    on conflict (source_key) do nothing;
  return new;
end $$;
create trigger unmatched_refund after insert on payments.unmatched for each row execute function payments.unmatched_refund();

-- The Razorpay function's side (service role only).
create or replace function payments.refunds_to_send(max_rows int default 20) returns setof payments.refunds
language plpgsql security definer set search_path = '' as $$
begin
  -- 'sending' older than 10 minutes: the function died mid-send. It is looked up at Razorpay before any resend.
  return query update payments.refunds set status = 'sending', attempts = attempts + 1, updated_at = now()
    where id in (select id from payments.refunds
                  where gateway_payment_id is not null
                    and (status = 'queued' or status = 'failed' and attempts < 5 and updated_at < now() - interval '30 minutes'
                         or status = 'sending' and updated_at < now() - interval '10 minutes')
                  order by created_at limit greatest(1, least(max_rows, 50)) for update skip locked)
    returning *;
end $$;

-- Record Razorpay's answer. 'processed' on unmatched money books the fee Razorpay kept (nothing else was in the books).
create or replace function payments.refund_result(refund uuid, gateway_refund text, result text, err text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare f payments.refunds; u payments.unmatched;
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
    if coalesce(u.fee_paise, 0) > 0 then
      perform ledger.post_entry('gateway_fee', 'gw-fee-unmatched:' || u.id, now(), null, 'Gateway fee kept on refunded unmatched payment', jsonb_build_array(
        jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'debit', 'paise', u.fee_paise),
        jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', u.fee_paise)));
    end if;
  end if;
end $$;

-- Razorpay payments still open after 15 minutes (the browser may have closed after paying): the function asks Razorpay.
create or replace function payments.open_gateway_payments() returns table (id uuid, gateway_order_id text, amount_paise bigint)
language sql stable security definer set search_path = '' as $$
  select p.id, p.gateway_order_id, p.amount_paise from payments.payments p
   where p.gateway = 'razorpay' and p.status = 'created' and p.gateway_order_id like 'order\_%' and p.gateway_order_id not like 'order\_pending\_%'
     and p.created_at < now() - interval '15 minutes' and p.created_at > now() - interval '3 days'
   order by p.created_at limit 50
$$;

-- capture_gateway with Razorpay's fee (as 0066, plus fee and tax). The 4-argument form stays for older callers.
create or replace function payments.capture_gateway(payment uuid, gateway_payment text, order_id text, amount bigint, fee bigint, tax bigint) returns text
language plpgsql security definer set search_path = '' as $$
declare p payments.payments; err text;
begin
  if gateway_payment is null or gateway_payment !~ '^pay_[A-Za-z0-9]{6,40}$' then raise exception 'Bad Razorpay payment id'; end if;
  if payment is null or order_id is null or amount is null or amount <= 0 then raise exception 'Payment does not match the order'; end if;
  select * into p from payments.payments where id = payment for update;
  if p.id is null or p.gateway is distinct from 'razorpay' then raise exception 'Payment not found'; end if;
  if p.gateway_order_id is distinct from order_id or p.amount_paise is distinct from amount then raise exception 'Payment does not match the order'; end if;
  if p.status = 'captured' and p.gateway_payment_id = gateway_payment then return 'already'; end if;
  if p.status = 'created' and not exists (select 1 from payments.unmatched u where u.gateway_payment_id = gateway_payment) then
    begin
      perform payments.capture_with_fee(payment, gateway_payment, payments.fee_for(amount, fee), tax);
      return 'captured';
    exception
      when deadlock_detected or serialization_failure or lock_not_available or query_canceled then raise;
      when others then get stacked diagnostics err = message_text;
    end;
  end if;
  insert into payments.unmatched (org_id, payment, gateway_payment_id, gateway_order_id, amount_paise, reason, fee_paise)
    values (p.org_id, payment, gateway_payment, order_id, amount,
            case when err is not null then 'Paid but could not be recorded: ' || err
                 when p.status = 'captured' then 'Second payment on an order already paid'
                 when p.status = 'created' then 'Listed earlier; refunded automatically'
                 else 'Paid after the payment was closed: ' || coalesce(p.failure_reason, p.status) end,
            case when fee >= 0 and fee < amount then fee end)
    on conflict (gateway_payment_id) do nothing;
  return 'unmatched';
end $$;

create or replace function payments.capture_gateway(payment uuid, gateway_payment text, order_id text, amount bigint) returns text
language sql security definer set search_path = '' as $$
  select payments.capture_gateway(payment, gateway_payment, order_id, amount, null::bigint, null::bigint)
$$;

-- ---------------------------------------------------------------------------------------------------------------------
-- Customer refunds QAPDA already books now also go back through the gateway (as 0035 / 0025, plus the refund request).
create or replace function b2c.cancel(ord uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if not (o.customer_id = auth.uid() and o.status in ('awaiting_payment', 'placed')
          or identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) and o.status in ('placed', 'accepted')
          or identity.is_qapda_staff() and o.status in ('awaiting_payment', 'placed', 'accepted')) then
    raise exception 'This order can no longer be cancelled here';
  end if;
  if o.payment_id is not null then perform payments.void_if_open(o.payment_id, 'Order cancelled'); end if;
  if o.paid_at is not null then
    perform ledger.post_entry('reversal', 'b2c-refund:' || ord, now(), null, 'Online order cancelled — refund', jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.total_paise),
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', o.total_paise)));
    if o.payment_id is not null then perform payments.request_refund(o.payment_id, o.total_paise, 'Online order cancelled', 'b2c-refund:' || ord); end if;
  end if;
  update b2c.orders set status = 'cancelled', cancelled_at = now(), cancel_reason = coalesce(nullif(trim(reason), ''), 'Cancelled') where id = ord;
end $$;

create or replace function b2c.refund_lines(ord uuid, lines uuid[], why text, key text) returns bigint
language plpgsql security definer set search_path = '' as $$
declare amt bigint; pay uuid;
begin
  select coalesce(sum(price_paise), 0) into amt from b2c.order_lines where order_id = ord and id = any (lines);
  if amt > 0 then
    perform ledger.post_entry('reversal', key, now(), null, why, jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', amt),
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', amt)));
    update b2c.orders set returned_paise = returned_paise + amt where id = ord returning payment_id into pay;
    if pay is not null then perform payments.request_refund(pay, amt, why, key); end if;
  end if;
  return amt;
end $$;

revoke execute on function payments.fee_for(bigint, bigint), payments.capture_with_fee(uuid, text, bigint, bigint),
  payments.request_refund(uuid, bigint, text, text), payments.unmatched_refund(), payments.refunds_to_send(int),
  payments.refund_result(uuid, text, text, text), payments.open_gateway_payments(),
  payments.capture_gateway(uuid, text, text, bigint, bigint, bigint), payments.capture_gateway(uuid, text, text, bigint),
  payments.capture(uuid, text) from public, anon, authenticated;
grant execute on function payments.capture_with_fee(uuid, text, bigint, bigint), payments.request_refund(uuid, bigint, text, text),
  payments.refunds_to_send(int), payments.refund_result(uuid, text, text, text), payments.open_gateway_payments(),
  payments.capture_gateway(uuid, text, text, bigint, bigint, bigint), payments.capture_gateway(uuid, text, text, bigint),
  payments.capture(uuid, text) to service_role;
revoke execute on function b2c.refund_lines(uuid, uuid[], text, text) from public, anon, authenticated;

-- Every 15 minutes the Razorpay function sends queued refunds and checks open payments (where the scheduler exists).
-- The function URL and its shared secret are read from Supabase Vault ('razorpay_sweep_url', 'razorpay_sweep_secret'),
-- set by hand on each project; nothing runs until both exist.
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net') and exists (select 1 from pg_extension where extname = 'pg_cron')
     and exists (select 1 from pg_extension where extname = 'supabase_vault') then
    create extension if not exists pg_net;
    perform cron.schedule('qapda-razorpay-sweep', '*/15 * * * *', $job$
      select net.http_post(url := u.decrypted_secret, headers := jsonb_build_object('Content-Type', 'application/json', 'x-qapda-sweep', s.decrypted_secret),
                           body := '{"action":"sweep"}'::jsonb)
        from vault.decrypted_secrets u, vault.decrypted_secrets s
       where u.name = 'razorpay_sweep_url' and s.name = 'razorpay_sweep_secret' $job$);
  end if;
end $$;
