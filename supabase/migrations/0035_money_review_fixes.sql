-- 0035 Fixes from the money review of PR #2 (docs/reviews/money-review-pr2.md) that need no new business rule. Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8).
--   S3  gateway fee on refills, dues and wallet recharges was never booked (escrow overstated). QAPDA bears it, as before.
--   S4  cancelling a paid online order "un-booked" the gateway fee; the gateway keeps it, so it stays QAPDA's cost.
--   S5  two balance-spending actions at once could overdraw a shop's balance / free limit or a brand's wallet.
--   A2  a decline racing another cashier's accept could cancel and refund an order that was just accepted.
--   A1  until Param decides, the home shop keeps its referral share even when it missed or declined (PRD 19.6 as written).

-- ---------------------------------------------------------------------------------------------------------
-- S3: book the gateway fee for purposes whose own posting records the full amount as cash in escrow.
create or replace function payments.capture(payment uuid, gateway_payment text) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments; fee bigint;
begin
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status = 'captured' then return; end if;
  if p.status <> 'created' then raise exception 'This payment already %', p.status; end if;
  fee := ((p.amount_paise * coalesce((payments.gateway() ->> 'fee_bps')::bigint, 200)) + 5000) / 10000;
  update payments.payments set status = 'captured', gateway_payment_id = gateway_payment, fee_paise = fee, decided_at = now() where id = payment;
  if p.purpose = 'pos_sale' then perform pos.payment_captured(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'refill' then perform orders.refill_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'due' then perform settle.due_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'b2c_order' then perform b2c.order_paid(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'wallet' then perform engage.recharge_paid(p.ref_id, payment, p.amount_paise);
  end if;
  -- refill_paid, due_paid and recharge_paid put the whole amount into escrow; the gateway kept its fee (core/ledger gatewayFee).
  if p.purpose in ('refill', 'due', 'wallet') and fee > 0 then
    perform ledger.post_entry('gateway_fee', 'gw-fee:' || payment, now(), null, 'Gateway fee', jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'debit', 'paise', fee),
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', fee)));
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- S4: refund the customer in full out of escrow; the gateway fee stays a QAPDA cost (as in b2c.refund_lines).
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
  end if;
  update b2c.orders set status = 'cancelled', cancelled_at = now(), cancel_reason = coalesce(nullif(trim(reason), ''), 'Cancelled') where id = ord;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- S5: one balance-spending action per shop at a time. The existing functions become the inner step (not callable from apps);
-- the public names take the shop's lock first, so the second action reads the balance after the first has posted.
alter function orders.place_refill(uuid, jsonb, text) rename to place_refill_unlocked;
alter function orders.place_refill_like(uuid, jsonb, text) rename to place_refill_like_unlocked;
revoke execute on function orders.place_refill_unlocked(uuid, jsonb, text), orders.place_refill_like_unlocked(uuid, jsonb, text) from public, authenticated;

create or replace function orders.place_refill(franchisee uuid, lines jsonb, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || franchisee));
  return orders.place_refill_unlocked(franchisee, lines, pay_method);
end $$;
create or replace function orders.place_refill_like(franchisee uuid, lines jsonb, order_kind text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || franchisee));
  return orders.place_refill_like_unlocked(franchisee, lines, order_kind);
end $$;
revoke execute on function orders.place_refill_like(uuid, jsonb, text) from public;
grant execute on function orders.place_refill(uuid, jsonb, text) to authenticated;

create or replace function engage.spend(org uuid, amount bigint, product text, key text, what text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if amount <= 0 then return; end if;
  perform pg_advisory_xact_lock(hashtext('wallet:' || org));
  if ledger.balance(org, 'wallet') < amount then
    raise exception 'Not enough credits: this costs %, your wallet has % — recharge first', '₹' || to_char(amount / 100.0, 'FM99,99,990.00'),
      '₹' || to_char(ledger.balance(org, 'wallet') / 100.0, 'FM99,99,990.00');
  end if;
  perform ledger.post_entry('wallet_usage', key, now(), null, what, jsonb_build_array(
    jsonb_build_object('org_id', org, 'account', 'wallet', 'side', 'debit', 'paise', amount),
    jsonb_build_object('org_id', null, 'account', case product when 'ai' then 'qapda_ai_credits' when 'whatsapp' then 'qapda_whatsapp_credits' else 'qapda_ads' end, 'side', 'credit', 'paise', amount)));
end $$;
revoke execute on function engage.spend(uuid, bigint, text, text, text) from public;

-- ---------------------------------------------------------------------------------------------------------
-- A1: the home shop keeps its territory referral share (PRD 19.6 rows 3–4) — decision 0025 §3 is on hold for Param.
create or replace function b2c.reroute(ord uuid, why text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; nxt uuid; d int;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.status <> 'placed' then return null; end if;
  insert into b2c.offers (order_id, shop_id, offered_at) values (ord, o.shop_id, coalesce(o.offered_at, o.paid_at, o.created_at)) on conflict do nothing;
  update b2c.offers set outcome = why, decided_at = now() where order_id = ord and shop_id = o.shop_id and outcome is null;
  select s.org_id, b2c.distance_m(o.lat, o.lng, s.lat, s.lng) into nxt, d
    from b2c.shop_profiles s join identity.organisations g on g.id = s.org_id
   where s.online and g.status = 'approved' and b2c.distance_m(o.lat, o.lng, s.lat, s.lng) <= s.radius_m
     and not exists (select 1 from b2c.offers f where f.order_id = ord and f.shop_id = s.org_id)
     and b2c.can_fill(s.org_id, ord)
   order by 2 limit 1;
  if nxt is null then
    update b2c.orders set escalated_at = coalesce(escalated_at, now()) where id = ord;
    return null;
  end if;
  update b2c.orders set shop_id = nxt, distance_m = d, offered_at = now() where id = ord;
  insert into b2c.offers (order_id, shop_id, offered_at) values (ord, nxt, now());
  return nxt;
end $$;

-- A2: decline locks the order first, so an accept by another cashier either wins (decline refused) or waits.
create or replace function b2c.decline(ord uuid, reason text) returns text
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Order not found'; end if;
  if o.status <> 'placed' then raise exception 'Only a new order can be declined (this one is %)', o.status; end if;
  if coalesce(length(trim(reason)), 0) < 3 then raise exception 'Say why you cannot take it'; end if;
  perform identity.audit(o.shop_id, 'online_order_declined', 'b2c.orders:' || ord, null, jsonb_build_object('reason', trim(reason)));
  if b2c.reroute(ord, 'declined') is not null then return 'moved'; end if;
  perform b2c.cancel(ord, 'No nearby shop could take it: ' || trim(reason));
  update b2c.offers set outcome = 'cancelled' where order_id = ord and shop_id = o.shop_id and outcome = 'declined';
  return 'cancelled';
end $$;

revoke execute on function b2c.reroute(uuid, text) from public;
grant execute on function b2c.decline(uuid, text), b2c.cancel(uuid, text) to authenticated;
grant execute on all functions in schema payments, orders, b2c, engage to service_role;
