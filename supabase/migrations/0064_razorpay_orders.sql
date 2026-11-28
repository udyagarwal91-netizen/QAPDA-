-- 0064 Razorpay orders (decision 0041). Additive. MONEY CODE: fresh review before merge (rule 8). Posts no entry.
-- The Razorpay server function (supabase/functions/razorpay) creates the Razorpay order and records its id here; it then
-- calls payments.capture (unchanged) only after checking Checkout's signature and Razorpay's own record of the payment.
-- Only the server (service_role) can call this — never an app.

create or replace function payments.attach_order(payment uuid, order_id text) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  if order_id !~ '^order_[A-Za-z0-9]{6,40}$' then raise exception 'Bad Razorpay order id'; end if;
  select * into p from payments.payments where id = payment for update;
  if p.id is null or p.gateway <> 'razorpay' then raise exception 'Payment not found'; end if;
  if p.status <> 'created' then raise exception 'This payment is already %', p.status; end if;
  if p.gateway_order_id = order_id then return; end if;                                  -- same order again: fine
  if p.gateway_order_id not like 'order_pending_%' then raise exception 'This payment already has a Razorpay order'; end if;
  update payments.payments set gateway_order_id = order_id where id = payment;
end $$;
revoke execute on function payments.attach_order(uuid, text) from public, anon, authenticated;
grant execute on function payments.attach_order(uuid, text) to service_role;
