-- 0038 Param's money rules of 27 Nov 2026 (money review S1, S2, A1/A4; decision 0028). Additive.
-- MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8).
--  (a) S1: the fee is reserved for the brand cost of every fee-funded piece the shop still holds (not yet past day 30).
--      An exit refund and a due recovery may use only the unreserved part; the fee never goes below zero — a day-30 cost
--      the fee cannot cover becomes a due on the shop.
--  (b) S2: refill pieces can be replaced or returned within 30 days. Their money is the refill money, not the fee:
--      replace — the replacement pieces are paid at day 30 from the refill money left in stock clearing, then the fee;
--      exit — the shop gets back the refill price it paid (Param: "A"), reversing the refill posting for that piece.
--  (c) A1/A4: the territory referral share is removed from the business model. Territory routing stays.

-- ---------------------------------------------------------------------------------------------------------
-- How each piece was funded, and at what prices (origin box → order kind; brand rate; refill price paid).
create or replace function orders.piece_cost(box text, sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select jsonb_build_object('kind', o.kind, 'brand_rate_paise', x.brand_rate_paise, 'refill_price_paise', x.refill_price_paise)
       from orders.packed_boxes pb join orders.sub_orders s on s.id = pb.sub_order_id join orders.b2b_orders o on o.id = s.order_id
       join orders.line_skus x on x.sub_order_id = s.id and x.sku_id = sku
      where pb.box_serial = box limit 1),
    jsonb_build_object('kind', 'first', 'brand_rate_paise', (select brand_rate_paise from catalog.skus where id = sku), 'refill_price_paise', null))
$$;

-- Inventory: the pieces a shop still holds that have not passed day 30 (on the shelf, sold, or in a return box not yet received).
create or replace function inventory.open_pieces(shop uuid) returns table (serial text, sku_id uuid, origin_box text)
language sql stable security definer set search_path = '' as $$
  select p.serial::text, p.sku_id,
         (select e.box_serial::text from inventory.scan_events e where e.piece_serial = p.serial and e.action = 'pack' order by e.id desc limit 1)
    from inventory.pieces p
   where p.holder_org_id = shop and p.closed_at is null and p.received_at is not null and p.status in ('received', 'sold', 'returned')
$$;
-- The origin box of given pieces (read before a return box is received, which clears the holder).
create or replace function inventory.pieces_origin(serials text[]) returns table (serial text, sku_id uuid, origin_box text)
language sql stable security definer set search_path = '' as $$
  select p.serial::text, p.sku_id,
         (select e.box_serial::text from inventory.scan_events e where e.piece_serial = p.serial and e.action = 'pack' order by e.id desc limit 1)
    from inventory.pieces p where p.serial = any (serials)
$$;

-- (a) The fee the shop's open fee-funded pieces still need, and the part of the fee that is free.
create or replace function settle.fee_reserved(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum((c ->> 'brand_rate_paise')::bigint), 0)::bigint
    from inventory.open_pieces(shop) p cross join lateral (select orders.piece_cost(p.origin_box, p.sku_id) c) x
   where c ->> 'kind' <> 'refill'
$$;
create or replace function settle.fee_free(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select greatest(ledger.balance(shop, 'franchisee_fee_held') - settle.fee_reserved(shop), 0)::bigint
$$;
-- Refill money in stock clearing not needed by open refill pieces (left over when refill pieces were sent back to replace).
create or replace function settle.refill_money_free(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select greatest(ledger.balance(shop, 'stock_clearing') - coalesce((
           select sum((c ->> 'brand_rate_paise')::bigint) from inventory.open_pieces(shop) p
            cross join lateral (select orders.piece_cost(p.origin_box, p.sku_id) c) x where c ->> 'kind' = 'refill'), 0), 0)::bigint
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Day-30 close: refill pieces from stock clearing; replacement pieces from refill money left over, then the fee;
-- everything else from the fee. Whatever the fee cannot cover becomes a due on the shop (the fee never goes negative).
create or replace function settle.run_day30(at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare g record; n int := 0; total bigint := 0; run uuid := gen_random_uuid(); from_clear bigint; from_fee bigint; from_shop bigint; lines jsonb;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the day-30 close'; end if;
  perform pg_advisory_xact_lock(hashtext('settle.run_day30'));   -- one run at a time (0034)
  for g in
    select q.* from (
      select d.brand_id, d.holder_id, (orders.piece_cost(d.origin_box, d.sku_id) ->> 'kind') kind,
             sum((orders.piece_cost(d.origin_box, d.sku_id) ->> 'brand_rate_paise')::bigint) amt, array_agg(d.serial) serials
        from inventory.pieces_due_day30(at) d group by 1, 2, 3) q
     order by q.holder_id, q.kind = 'refill' desc, q.brand_id, q.kind
  loop
    perform pg_advisory_xact_lock(hashtext('shop-balance:' || g.holder_id));
    if g.kind = 'refill' then
      from_clear := g.amt; from_fee := 0;
    else
      -- These pieces leave the reserve as they close, so they may use the fee they reserved.
      from_clear := case when g.kind = 'replace' then least(g.amt, settle.refill_money_free(g.holder_id)) else 0 end;
      from_fee := least(g.amt - from_clear, greatest(ledger.balance(g.holder_id, 'franchisee_fee_held'), 0));
    end if;
    from_shop := g.amt - from_clear - from_fee;
    lines := jsonb_build_array(jsonb_build_object('org_id', g.brand_id, 'account', 'brand_payable', 'side', 'credit', 'paise', g.amt));
    if from_clear > 0 then lines := lines || jsonb_build_object('org_id', g.holder_id, 'account', 'stock_clearing', 'side', 'debit', 'paise', from_clear); end if;
    if from_fee > 0 then lines := lines || jsonb_build_object('org_id', g.holder_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', from_fee); end if;
    if from_shop > 0 then lines := lines || jsonb_build_object('org_id', g.holder_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', from_shop); end if;
    perform ledger.post_entry('piece_day30_close', 'day30:' || run || ':' || g.brand_id || ':' || g.holder_id || ':' || g.kind, at, null,
      array_length(g.serials, 1) || ' piece(s) past day 30' || case when from_shop > 0 then ' — fee short, charged to the shop' else '' end, lines);
    perform inventory.close_pieces(g.serials, at);
    n := n + array_length(g.serials, 1); total := total + g.amt;
  end loop;
  insert into settle.day30_runs (id, run_at, run_by, pieces, brand_paise) values (run, at, auth.uid(), n, total);
  return jsonb_build_object('pieces', n, 'brand_paise', total);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- (a) Due recovery uses only the free fee (0037's checks kept).
create or replace function settle.recover_due(statement uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; take bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can recover dues'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if now() <= s.due_by then raise exception 'The shop has until % to pay', to_char(s.due_by at time zone 'Asia/Kolkata', 'DD Mon YYYY HH24:MI'); end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));
  if ledger.balance(s.org_id, 'franchisee_payable') > -s.amount_paise then
    raise exception 'The shop''s balance has changed since this due was made — do not recover it; cancel it and run the settlement again';
  end if;
  take := least(s.amount_paise, settle.fee_free(s.org_id));   -- the fee reserved for open pieces stays (decision 0028)
  if take > 0 then
    perform ledger.post_entry('due_recovered_from_fee', 'recover:' || statement, now(), null, 'Due recovered from the fee', jsonb_build_array(
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', take),
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', take)));
  end if;
  update settle.statements set status = case when take = s.amount_paise then 'recovered' else 'part_recovered' end, recovered_paise = take,
    settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'due_recovered', 'settle.statements:' || statement, null,
    jsonb_build_object('amount_paise', s.amount_paise, 'recovered', take, 'fee_reserved', settle.fee_reserved(s.org_id)));
  return take;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- (a)+(b) The brand receives a return box. Exit: fee-funded pieces → half their MRP from the free fee; refill pieces →
-- the refill price paid, by reversing that piece's refill posting. Replace: nothing moves now (the credit is goods).
create or replace function orders.inspect_return(ret uuid, found_pieces text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r orders.returns; res jsonb; fs text[] := array(select upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(found_pieces, '{}')) x);
        refund bigint := 0; fee_mrp bigint := 0; fee_refund bigint := 0; refill_pay bigint := 0; refill_brand bigint := 0; c record; k jsonb; mrp bigint; lines jsonb;
begin
  select * into r from orders.returns where id = ret for update;
  if r.id is null or not identity.can_act(r.brand_id, array['brand_owner', 'packing']) then raise exception 'Return not found'; end if;
  if r.status <> 'sent' then raise exception 'This return is %', r.status; end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || r.org_id));
  -- How the pieces in the box were funded (read before the brand receives them, which clears the shop as holder).
  for c in select o.serial, o.sku_id, o.origin_box from inventory.pieces_origin(array(select x from unnest(r.pieces) x where x = any (fs))) o loop
    k := orders.piece_cost(c.origin_box, c.sku_id);
    mrp := (select mrp_paise from catalog.skus where id = c.sku_id);
    if k ->> 'kind' = 'refill' and k ->> 'refill_price_paise' is not null then
      refill_pay := refill_pay + (k ->> 'refill_price_paise')::bigint; refill_brand := refill_brand + (k ->> 'brand_rate_paise')::bigint;
    else
      fee_mrp := fee_mrp + mrp;
    end if;
  end loop;
  res := inventory.receive_return_box(r.box_serial, r.brand_id, fs);
  if r.purpose = 'exit' then
    -- core/ledger feeRefund: half the MRP of fee-funded goods returned, from the fee no open piece still needs.
    fee_refund := least(fee_mrp / 2, settle.fee_free(r.org_id));
    if fee_refund > 0 then
      perform ledger.post_entry('fee_refund', 'return-refund:' || ret, now(), null, 'Exit refund, return box ' || r.box_serial, jsonb_build_array(
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', fee_refund),
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', fee_refund)));
    end if;
    -- core/ledger refillReturned: the refill price back to the shop; stock clearing and QAPDA's share reversed.
    if refill_pay > 0 then
      lines := jsonb_build_array(
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', refill_pay),
        jsonb_build_object('org_id', r.org_id, 'account', 'stock_clearing', 'side', 'debit', 'paise', refill_brand));
      if refill_pay > refill_brand then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'debit', 'paise', refill_pay - refill_brand);
      elsif refill_pay < refill_brand then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'credit', 'paise', refill_brand - refill_pay);
      end if;
      perform ledger.post_entry('reversal', 'return-refill:' || ret, now(), null, 'Refill pieces returned on exit, box ' || r.box_serial, lines);
    end if;
    refund := fee_refund + refill_pay;
  end if;
  update orders.returns set status = 'inspected', inspected_by = auth.uid(), inspected_at = now(),
    accepted = array(select jsonb_array_elements_text(res -> 'found')), missing = array(select jsonb_array_elements_text(res -> 'missing')),
    accepted_mrp = (res ->> 'found_mrp')::bigint, refund_paise = refund where id = ret;
  if jsonb_array_length(res -> 'missing') > 0 then
    insert into orders.discrepancies (kind, return_id, org_id, franchisee_id, reported_by_org, box_serials, pieces, note, raised_by)
      values ('return_missing', ret, r.brand_id, r.org_id, r.brand_id, array[r.box_serial], array(select jsonb_array_elements_text(res -> 'missing')),
              'Pieces missing from a return box', auth.uid());
  end if;
  perform identity.audit(r.brand_id, 'return_inspected', 'orders.returns:' || ret, null,
    res || jsonb_build_object('refund_paise', refund, 'fee_refund_paise', fee_refund, 'refill_refund_paise', refill_pay));
  return res || jsonb_build_object('refund_paise', refund, 'fee_refund_paise', fee_refund, 'refill_refund_paise', refill_pay, 'purpose', r.purpose);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- (c) No territory referral share at settlement (otherwise as 0036).
create or replace function b2c.settle_due(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; t jsonb := b2c.terms(); kept bigint; kept_own bigint; kept_mrp bigint; cut_bps bigint; cut bigint; svc bigint; rider bigint; n int := 0; lines jsonb; shop bigint;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can settle online orders'; end if;
  for o in select * from b2c.orders x where x.status in ('delivered', 'returned') and x.completed_at is null
             and x.delivered_at <= at - make_interval(hours => (t ->> 'return_hours')::int)
             and not exists (select 1 from b2c.returns r where r.order_id = x.id and r.status in ('requested', 'approved', 'picked_up')) for update loop
    kept := o.items_paise - o.returned_paise;
    kept_own := coalesce((select sum(price_paise) from b2c.order_lines where order_id = o.id and own_item_id is not null and returned is null), 0);
    kept_mrp := coalesce((select sum(coalesce(mrp_paise, price_paise)) from b2c.order_lines where order_id = o.id and sku_id is not null and returned is null), 0);
    cut_bps := coalesce((select online_cut_bps from b2c.shop_profiles where org_id = o.shop_id), (t ->> 'online_cut_bps')::bigint);
    cut := (kept - kept_own) - (kept_mrp - (kept_mrp * cut_bps + 5000) / 10000);                     -- may be negative: QAPDA funds the offer
    svc := (kept_own * coalesce((t ->> 'own_service_bps')::bigint, 500) + 5000) / 10000;          -- own goods: service charge
    shop := kept - cut - svc;                                                                       -- QAPDA pays the gateway fee (0027)
    lines := jsonb_build_array();
    if kept > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', kept); end if;
    if cut > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut);
    elsif cut < 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'debit', 'paise', -cut); end if;
    if svc > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_service_charge', 'side', 'credit', 'paise', svc); end if;
    if shop > 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', shop);
    elsif shop < 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', -shop);
    end if;
    if jsonb_array_length(lines) >= 2 then perform ledger.post_entry('online_sale', 'b2c-sale:' || o.id, at, null, 'Online sale', lines); end if;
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

-- The shop's money screen shows how much of the fee is free.
create or replace function settle.my_fee(org uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or identity.can_act(org, array['franchisee_owner'])) then raise exception 'Not allowed'; end if;
  return jsonb_build_object('held_paise', ledger.balance(org, 'franchisee_fee_held'), 'reserved_paise', settle.fee_reserved(org), 'free_paise', settle.fee_free(org));
end $$;

revoke execute on function orders.piece_cost(text, uuid), inventory.open_pieces(uuid), inventory.pieces_origin(text[]), settle.fee_reserved(uuid),
  settle.fee_free(uuid), settle.refill_money_free(uuid) from public;
grant execute on function settle.my_fee(uuid) to authenticated;
grant execute on all functions in schema settle, orders, inventory, b2c to service_role;
