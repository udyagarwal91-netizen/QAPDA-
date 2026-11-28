-- 0066 Fixes from the fresh money review of 0065 (docs/reviews/money-review-pr2.md, "Review of 0065"). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). Posts no ledger entry of its own.
--   S1  capture_gateway locks the payment row, then the owner (bill / refill / due / order / recharge) locks its own row.
--       Every cancel path locks in the other order (owner row, then payments.void_if_open), so a cancel at the same moment
--       deadlocks. When capture lost, the whole call rolled back: Razorpay had the money, the payment was then voided, and
--       nothing was listed. Now:
--         - a lock clash (deadlock, serialisation, lock timeout) is passed back unchanged so the Razorpay function retries
--           the whole call (after the cancel commits, the retry lists the money in payments.unmatched);
--         - any other error from recording the money (an owner refusing it) lists it in payments.unmatched instead of
--           losing it, and nothing is posted;
--         - a Razorpay payment already listed is never recorded later by a retry: it stays with staff (Q2).
--   S3  Missing (null) inputs are refused; the order and amount checks are null-safe.

create or replace function payments.capture_gateway(payment uuid, gateway_payment text, order_id text, amount bigint) returns text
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
      perform payments.capture(payment, gateway_payment);
      return 'captured';
    exception
      when deadlock_detected or serialization_failure or lock_not_available or query_canceled then raise;
      when others then get stacked diagnostics err = message_text;
    end;
  end if;
  insert into payments.unmatched (org_id, payment, gateway_payment_id, gateway_order_id, amount_paise, reason)
    values (p.org_id, payment, gateway_payment, order_id, amount,
            case when err is not null then 'Paid but could not be recorded: ' || err
                 when p.status = 'captured' then 'Second payment on an order already paid'
                 when p.status = 'created' then 'Listed earlier; staff to match or refund'
                 else 'Paid after the payment was closed: ' || coalesce(p.failure_reason, p.status) end)
    on conflict (gateway_payment_id) do nothing;
  return 'unmatched';
end $$;
revoke execute on function payments.capture_gateway(uuid, text, text, bigint) from public, anon, authenticated;
grant execute on function payments.capture_gateway(uuid, text, text, bigint) to service_role;
