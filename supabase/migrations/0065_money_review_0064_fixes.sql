-- 0065 Fixes from the money review of 0064 (docs/reviews/money-review-pr2.md, "Review of 0064 + Razorpay function"). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). Posts no ledger entry of its own.
--   R1  Money Razorpay took for a QAPDA payment that is no longer open (order cancelled, a second payment on the same
--       order) was refused and forgotten: no record, no refund. It is now written to payments.unmatched for staff.
--   R2  The check "is this payment still open?" and the capture now happen under one row lock (payments.capture_gateway),
--       so a cancel racing a verify cannot slip between them, and a retried verify of a recorded payment answers "paid".

create table payments.unmatched (
  id                  uuid primary key default gen_random_uuid(),
  org_id              uuid not null references identity.organisations(id),   -- the shop / brand the payment was for
  payment             uuid not null references payments.payments(id),
  gateway_payment_id  text not null unique,                                    -- one row per Razorpay payment
  gateway_order_id    text not null,
  amount_paise        bigint not null check (amount_paise > 0),
  reason              text not null,
  created_at          timestamptz not null default now(),
  resolved_at         timestamptz,
  resolved_by         uuid,
  resolution          text
);
alter table payments.unmatched enable row level security;
create policy unmatched_staff on payments.unmatched for select to authenticated using (identity.is_qapda_staff());
revoke all on payments.unmatched from public, anon, authenticated;
grant select on payments.unmatched to authenticated;
grant all on payments.unmatched to service_role;

-- Called only by the Razorpay server function after Razorpay itself says the payment is captured for this order,
-- this amount, in INR. Returns 'captured' (money recorded now), 'already' (this same Razorpay payment was recorded
-- before — a retry), or 'unmatched' (the QAPDA payment is closed or was paid by another Razorpay payment: the money is
-- listed in payments.unmatched for staff and nothing is posted).
create or replace function payments.capture_gateway(payment uuid, gateway_payment text, order_id text, amount bigint) returns text
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  if gateway_payment !~ '^pay_[A-Za-z0-9]{6,40}$' then raise exception 'Bad Razorpay payment id'; end if;
  select * into p from payments.payments where id = payment for update;
  if p.id is null or p.gateway <> 'razorpay' then raise exception 'Payment not found'; end if;
  if p.gateway_order_id <> order_id or p.amount_paise <> amount then raise exception 'Payment does not match the order'; end if;
  if p.status = 'captured' and p.gateway_payment_id = gateway_payment then return 'already'; end if;
  if p.status = 'created' then
    perform payments.capture(payment, gateway_payment);
    return 'captured';
  end if;
  insert into payments.unmatched (org_id, payment, gateway_payment_id, gateway_order_id, amount_paise, reason)
    values (p.org_id, payment, gateway_payment, order_id, amount,
            case when p.status = 'captured' then 'Second payment on an order already paid' else 'Paid after the payment was closed: ' || coalesce(p.failure_reason, p.status) end)
    on conflict (gateway_payment_id) do nothing;
  return 'unmatched';
end $$;
revoke execute on function payments.capture_gateway(uuid, text, text, bigint) from public, anon, authenticated;
grant execute on function payments.capture_gateway(uuid, text, text, bigint) to service_role;
