-- 0036 QAPDA pays the payment-gateway fee on every sale (Param, 27 Nov 2026; decision 0027). Additive.
-- MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8).
-- Before: the shop was paid an online sale or a POS UPI/card sale less the gateway fee. Now the shop gets the full amount
-- (online: price less QAPDA's cut / service charge) and the fee stays QAPDA's cost, paid out of its own margin.
-- The fee was already booked as QAPDA's cost when the customer paid (customer_payment); settlement no longer recovers it.

-- Online settlement: the shop's share no longer has the gateway fee taken out.
create or replace function b2c.settle_due(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; t jsonb := b2c.terms(); kept bigint; kept_own bigint; kept_mrp bigint; cut_bps bigint; cut bigint; svc bigint; fee bigint; rider bigint; n int := 0; lines jsonb; shop bigint; refer bigint;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can settle online orders'; end if;
  for o in select * from b2c.orders x where x.status in ('delivered', 'returned') and x.completed_at is null
             and x.delivered_at <= at - make_interval(hours => (t ->> 'return_hours')::int)
             and not exists (select 1 from b2c.returns r where r.order_id = x.id and r.status in ('requested', 'approved', 'picked_up')) for update loop
    kept := o.items_paise - o.returned_paise;
    kept_own := coalesce((select sum(price_paise) from b2c.order_lines where order_id = o.id and own_item_id is not null and returned is null), 0);
    -- Brand goods: the shop is paid as if sold at MRP less the (agreed) cut; a QAPDA discount comes out of QAPDA's cut (PRD 17.3).
    kept_mrp := coalesce((select sum(coalesce(mrp_paise, price_paise)) from b2c.order_lines where order_id = o.id and sku_id is not null and returned is null), 0);
    cut_bps := coalesce((select online_cut_bps from b2c.shop_profiles where org_id = o.shop_id), (t ->> 'online_cut_bps')::bigint);
    cut := (kept - kept_own) - (kept_mrp - (kept_mrp * cut_bps + 5000) / 10000);                     -- may be negative: QAPDA funds the offer
    svc := (kept_own * coalesce((t ->> 'own_service_bps')::bigint, 500) + 5000) / 10000;          -- own goods: service charge
    fee := coalesce(o.gateway_fee_paise, 0);
    shop := kept - cut - svc;                                        -- QAPDA pays the gateway fee (decision 0027)
    lines := jsonb_build_array();
    if kept > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', kept); end if;
    if cut > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut);
    elsif cut < 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'debit', 'paise', -cut); end if;
    if svc > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_service_charge', 'side', 'credit', 'paise', svc); end if;
    if shop > 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', shop);
    elsif shop < 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', -shop);
    end if;
    if jsonb_array_length(lines) >= 2 then perform ledger.post_entry('online_sale', 'b2c-sale:' || o.id, at, null, 'Online sale', lines); end if;
    -- Territory referral share (core/ledger referralShare): from the fulfilling shop to the home shop, on brand goods kept.
    refer := ((kept - kept_own) * coalesce((t ->> 'referral_bps')::bigint, 300) + 5000) / 10000;
    if o.home_shop_id is not null and o.home_shop_id <> o.shop_id and refer > 0 then
      perform ledger.post_entry('referral_share', 'b2c-referral:' || o.id, at, null, 'Territory referral share', jsonb_build_array(
        jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', refer),
        jsonb_build_object('org_id', o.home_shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', refer)));
    end if;
    if o.delivery_by = 'own' and o.delivery_fee_paise > 0 then
      perform ledger.post_entry('delivery_fee', 'b2c-delivery:' || o.id, at, null, 'Delivery fee — own boy', jsonb_build_array(
        jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.delivery_fee_paise),
        jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', o.delivery_fee_paise)));
    elsif o.delivery_by = 'qapda' then
      rider := (t ->> 'rider_paise')::bigint;
      lines := jsonb_build_array(jsonb_build_object('org_id', o.rider_org, 'account', 'rider_payable', 'side', 'credit', 'paise', rider));
      if o.delivery_fee_paise > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.delivery_fee_paise); end if;
      if o.delivery_fee_paise > rider then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_delivery', 'side', 'credit', 'paise', o.delivery_fee_paise - rider);
      elsif o.delivery_fee_paise < rider then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_delivery', 'side', 'debit', 'paise', rider - o.delivery_fee_paise);
      end if;
      if rider > 0 then perform ledger.post_entry('delivery_fee', 'b2c-delivery:' || o.id, at, null, 'Delivery — QAPDA fleet', lines); end if;
    end if;
    update b2c.orders set status = case when status = 'returned' then 'returned' else 'completed' end, completed_at = at where id = o.id;
    n := n + 1;
  end loop;
  return n;
end $$;


-- POS UPI / card: the full amount to the shop; the fee is QAPDA's cost (core/ledger posDigitalPayment).
create or replace function pos.payment_captured(sale uuid, payment uuid, amount bigint, fee bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare s pos.sales; lines jsonb;
begin
  select * into s from pos.sales where id = sale for update;
  if s.id is null or s.payment_id is distinct from payment then raise exception 'Sale not found for this payment'; end if;
  if amount <> s.total_paise then raise exception 'Payment amount does not match the bill'; end if;
  if s.status = 'awaiting_payment' then perform pos.complete_sale(sale); end if;
  -- A payment for a bill that was cancelled meanwhile still posts: the money is the shop's (QAPDA staff follow up).
  lines := jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', amount - fee),
    jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', amount));
  if fee > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'debit', 'paise', fee); end if;
  perform ledger.post_entry('pos_digital_payment', 'pos:' || payment, now(), null, 'POS ' || s.method || ' sale', lines);
end $$;
revoke execute on function pos.payment_captured(uuid, uuid, bigint, bigint) from public;
grant execute on function pos.payment_captured(uuid, uuid, bigint, bigint), b2c.settle_due(timestamptz) to service_role;
