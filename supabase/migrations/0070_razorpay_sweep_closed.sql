-- 0070 The sweep also looks at recently closed Razorpay payments (review of 0067, U8). Additive. MONEY CODE: needs a fresh
-- review before merge (CLAUDE.md rule 8). Posts nothing itself; no new business rule (decision 0042 §2 as written).
--   U8  Money paid after its QAPDA payment was closed (order cancelled while paying), or a second payment on an order
--       already paid, was found only by the browser's verify or the webhook. If both were missed, nothing refunded it.
--       Now the sweep also asks Razorpay about payments closed in the last 3 days and payments captured in the last
--       2 hours; any other captured Razorpay payment on those orders goes through payments.capture_gateway, which lists
--       it in payments.unmatched, and it is refunded in full automatically. Rotates like 0069 (checked longest ago first).

create or replace function payments.closed_gateway_payments() returns table (id uuid, gateway_order_id text, amount_paise bigint, status text, gateway_payment_id text)
language plpgsql volatile security definer set search_path = '' as $$
begin
  return query update payments.payments p set gateway_checked_at = now()
    where p.id in (select q.id from payments.payments q
                    where q.gateway = 'razorpay' and q.gateway_order_id like 'order\_%' and q.gateway_order_id not like 'order\_pending\_%'
                      and (q.status = 'failed' and q.decided_at > now() - interval '3 days'
                           or q.status = 'captured' and q.decided_at > now() - interval '2 hours')
                      and (q.gateway_checked_at is null or q.gateway_checked_at < now() - interval '10 minutes')
                    order by q.gateway_checked_at nulls first, q.decided_at limit 30 for update skip locked)
    returning p.id, p.gateway_order_id, p.amount_paise, p.status, p.gateway_payment_id;
end $$;
revoke execute on function payments.closed_gateway_payments() from public, anon, authenticated;
grant execute on function payments.closed_gateway_payments() to service_role;
