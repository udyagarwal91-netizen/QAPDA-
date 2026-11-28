-- 0071 Fixes from the money review of 0069-0070 (docs/reviews/money-review-pr2.md, "Review of 0069-0070"). Additive.
-- No new business rule: decision 0042 as written. Posts no ledger entry. MONEY CODE: needs its own fresh review before
-- merge (CLAUDE.md rule 8).
--   V1  The closed-payments sweep (0070) put a payment just closed or just paid behind every closed payment checked
--       longer ago. With more than ~240 closed payments in 3 days (every cancelled checkout counts), a payment captured
--       after the open sweep had asked about it was not looked at again inside its 2-hour window, so a second payment on
--       it depended on the webhook alone. Now a payment not asked about since it was closed or paid comes first, and
--       captured payments are watched for 3 days, like closed ones (late money can arrive that late). The number of
--       Razorpay calls per sweep does not change (30 at most).
--   V4  A refund Razorpay itself failed (final) could be turned back to 'sent' when the sweep's "still pending" touch
--       (U7) crossed a refund.failed webhook. It now stays failed.

-- V1 ------------------------------------------------------------------------------------------------------------------
create or replace function payments.closed_gateway_payments() returns table (id uuid, gateway_order_id text, amount_paise bigint, status text, gateway_payment_id text)
language plpgsql volatile security definer set search_path = '' as $$
begin
  return query update payments.payments p set gateway_checked_at = now()
    where p.id in (select q.id from payments.payments q
                    where q.gateway = 'razorpay' and q.gateway_order_id like 'order\_%' and q.gateway_order_id not like 'order\_pending\_%'
                      and q.status in ('failed', 'captured') and q.decided_at > now() - interval '3 days'
                      and (q.gateway_checked_at is null or q.gateway_checked_at < now() - interval '10 minutes')
                    order by (q.gateway_checked_at is null or q.gateway_checked_at < q.decided_at) desc,   -- not asked since it closed
                             q.gateway_checked_at nulls first, q.decided_at
                    limit 30 for update skip locked)
    returning p.id, p.gateway_order_id, p.amount_paise, p.status, p.gateway_payment_id;
end $$;

-- V4 ------------------------------------------------------------------------------------------------------------------
create or replace function payments.refund_result(refund uuid, gateway_refund text, result text, err text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare f payments.refunds; u payments.unmatched; fee bigint;
begin
  if result not in ('sent', 'processed', 'failed') then raise exception 'Bad refund result'; end if;
  select * into f from payments.refunds where id = refund for update;
  if f.id is null then raise exception 'Refund not found'; end if;
  if f.status = 'processed' then return; end if;                       -- final; repeated webhooks change nothing
  if f.status = 'failed' and f.gateway_refund_id is not null and result = 'sent' then return; end if;   -- failed at Razorpay: final (V4)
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

revoke execute on function payments.closed_gateway_payments(), payments.refund_result(uuid, text, text, text) from public, anon, authenticated;
grant execute on function payments.closed_gateway_payments(), payments.refund_result(uuid, text, text, text) to service_role;
