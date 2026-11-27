-- 0027 The shop's own products online (PRD 4.3, 19.4, 17.4, 20.2; decision 0022). Additive.
-- MONEY CODE: the replaced online settlement charges QAPDA's service charge (default 5%, OPEN-QUESTIONS #3) on own products
-- kept by the customer, and the cut (15%) on brand goods. Separate fresh review before merge (CLAUDE.md rule 8).
-- The owner asks to list own products online; at most 25 per shop (PRD: 20–30, configurable); QAPDA approves or rejects
-- (catalogue quality). Approved, in-stock items appear in the customer app as "Sold by <shop>" at the shop's own price; an
-- order with shop products goes to that shop. Own products are not returnable online (shop's own goods, its policy later).

alter table catalog.own_items add column online_status text not null default 'off' check (online_status in ('off', 'requested', 'approved', 'rejected'));
alter table catalog.own_items add column online_note text;
alter table b2c.order_lines alter column sku_id drop not null;
alter table b2c.order_lines add column own_item_id uuid references catalog.own_items(id);
alter table b2c.order_lines add constraint b2c_line_kind check ((sku_id is null) <> (own_item_id is null));

-- Catalog: one own item for orders and invoices.
create or replace function catalog.own_item_brief(item uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', i.id, 'org_id', i.org_id, 'label', concat_ws(' · ', p.name, i.colour, i.size), 'price_paise', i.price_paise,
                            'hsn', p.hsn, 'gst_bps', p.gst_bps, 'stock', i.stock, 'online_status', i.online_status, 'active', i.active)
    from catalog.own_items i join catalog.products p on p.id = i.product_id where i.id = item
$$;

-- The owner asks to sell an own product online (or takes it off). Cap per shop.
create or replace function catalog.request_own_online(shop uuid, item uuid, on_line boolean) returns text
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items; cap int := coalesce((select (value ->> 'cap')::int from config.settings where key = 'own_online'), 25);
begin
  if not config.switch_on('b2c.own_online') then raise exception 'Selling your own products online is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner can do this'; end if;
  select * into it from catalog.own_items where id = item and org_id = shop for update;
  if it.id is null then raise exception 'Product not found'; end if;
  if not on_line then update catalog.own_items set online_status = 'off' where id = item; return 'off'; end if;
  if it.online_status in ('requested', 'approved') then return it.online_status; end if;
  if (select count(*) from catalog.own_items where org_id = shop and online_status in ('requested', 'approved')) >= cap then
    raise exception 'You can sell at most % of your own products online', cap;
  end if;
  update catalog.own_items set online_status = 'requested', online_note = null where id = item;
  return 'requested';
end $$;

-- QAPDA approves or rejects (catalogue quality; PRD 4.3, 19.4).
create or replace function catalog.decide_own_online(item uuid, approve boolean, reason_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff decide online listings'; end if;
  select * into it from catalog.own_items where id = item for update;
  if it.id is null or it.online_status <> 'requested' then raise exception 'Not waiting for a decision'; end if;
  if not approve and coalesce(trim(reason_text), '') = '' then raise exception 'Give the shop a reason'; end if;
  update catalog.own_items set online_status = case when approve then 'approved' else 'rejected' end, online_note = nullif(trim(reason_text), '') where id = item;
  perform identity.audit(it.org_id, 'own_online_decided', 'catalog.own_items:' || item, null, jsonb_build_object('approved', approve, 'note', reason_text));
end $$;

-- Customers: shop products listed online near them (approved, in stock, shop online and in range).
create or replace function b2c.nearby_own(lat double precision, lng double precision) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('own_item_id', i.id, 'shop', o.name, 'shop_id', o.id, 'name', p.name, 'colour', i.colour, 'size', i.size,
           'price_paise', i.price_paise, 'mrp_paise', i.mrp_paise, 'in_stock', i.stock) order by p.name), '[]'::jsonb)
    from catalog.own_items i join catalog.products p on p.id = i.product_id join identity.organisations o on o.id = i.org_id
    join b2c.shop_profiles s on s.org_id = i.org_id
   where i.online_status = 'approved' and i.active and i.stock > 0 and s.online and o.status = 'approved'
     and b2c.distance_m(nearby_own.lat, nearby_own.lng, s.lat, s.lng) <= s.radius_m and config.switch_on('b2c.own_online')
$$;

-- Replaced 0023/0025 functions: orders, picking, delivery, returns and settlement handle shop products.
create or replace function b2c.place_order(lines jsonb, address text, lat double precision, lng double precision, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare shop record; ord uuid; items bigint := 0; fee bigint; l jsonb; k jsonb; i int; p jsonb; phone text; best uuid; dist int; own_shop uuid; oi jsonb;
begin
  if not config.switch_on('b2c.orders') then raise exception 'Online ordering is not open yet'; end if;
  if auth.uid() is null then raise exception 'Log in with your mobile number to order'; end if;
  if pay_method not in ('upi', 'card') then raise exception 'Choose UPI or card'; end if;
  if coalesce(length(trim(address)), 0) < 8 then raise exception 'Enter the delivery address'; end if;
  if jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'Your cart is empty'; end if;
  if (select sum((x ->> 'qty')::int) from jsonb_array_elements(lines) x) > 20 then raise exception 'At most 20 pieces in one order'; end if;
  -- A shop's own products can only come from that shop (PRD 4.3): the order goes there.
  if (select count(distinct catalog.own_item_brief((x ->> 'own_item_id')::uuid) ->> 'org_id') from jsonb_array_elements(lines) x where x ? 'own_item_id') > 1 then
    raise exception 'Shop products from different shops must be ordered separately';
  end if;
  own_shop := (select (catalog.own_item_brief((x ->> 'own_item_id')::uuid) ->> 'org_id')::uuid from jsonb_array_elements(lines) x where x ? 'own_item_id' limit 1);
  -- Nearest online shop in range that has every item in the quantity asked (one shop per order).
  for shop in
    select s.org_id, b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) d from b2c.shop_profiles s join identity.organisations o on o.id = s.org_id
     where s.online and o.status = 'approved' and b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) <= s.radius_m
       and (own_shop is null or s.org_id = own_shop) order by 2
  loop
    if not exists (select 1 from jsonb_array_elements(lines) x where x ? 'own_item_id'
                    and coalesce((catalog.own_item_brief((x ->> 'own_item_id')::uuid) ->> 'stock')::int, 0)
                        - coalesce((select count(*) from b2c.order_lines ol join b2c.orders oo on oo.id = ol.order_id
                                     where ol.own_item_id = (x ->> 'own_item_id')::uuid and oo.status in ('awaiting_payment', 'placed', 'accepted')), 0)
                        < (x ->> 'qty')::int)
       and not exists (select 1 from jsonb_array_elements(lines) x
                    where x ? 'sku_id' and coalesce((select c.n from inventory.shop_sku_counts(shop.org_id) c where c.sku_id = (x ->> 'sku_id')::uuid), 0)
                        - coalesce((select count(*) from b2c.order_lines ol join b2c.orders oo on oo.id = ol.order_id
                                     where oo.shop_id = shop.org_id and ol.sku_id = (x ->> 'sku_id')::uuid and ol.piece_serial is null
                                       and oo.status in ('awaiting_payment', 'placed', 'accepted')), 0)
                        < (x ->> 'qty')::int) then
      best := shop.org_id; dist := shop.d; exit;
    end if;
  end loop;
  if best is null then raise exception 'Sorry — no nearby shop has all of these right now. Try fewer items.'; end if;
  select u.phone into phone from auth.users u where u.id = auth.uid();
  insert into b2c.orders (customer_id, customer_phone, shop_id, items_paise, delivery_fee_paise, total_paise, address, lat, lng, distance_m, otp)
    values (auth.uid(), phone, best, 0, 0, 0, trim(address), lat, lng, dist, lpad((floor(random() * 10000))::int::text, 4, '0')) returning id into ord;
  for l in select * from jsonb_array_elements(lines) loop
    if l ? 'own_item_id' then
      oi := catalog.own_item_brief((l ->> 'own_item_id')::uuid);
      if oi is null or oi ->> 'online_status' <> 'approved' or not (oi ->> 'active')::boolean then raise exception 'A shop product is no longer available'; end if;
      for i in 1..(l ->> 'qty')::int loop
        insert into b2c.order_lines (order_id, own_item_id, label, price_paise) values (ord, (oi ->> 'id')::uuid, oi ->> 'label', (oi ->> 'price_paise')::bigint);
        items := items + (oi ->> 'price_paise')::bigint;
      end loop;
      continue;
    end if;
    k := catalog.sku_for_order((l ->> 'sku_id')::uuid);
    if k is null or not (k ->> 'sellable')::boolean then raise exception 'An item is no longer available'; end if;
    for i in 1..(l ->> 'qty')::int loop
      insert into b2c.order_lines (order_id, sku_id, label, price_paise) values (ord, (k ->> 'id')::uuid, k ->> 'label', (k ->> 'price_paise')::bigint);
      items := items + (k ->> 'price_paise')::bigint;
    end loop;
  end loop;
  fee := b2c.delivery_fee(items);
  update b2c.orders set items_paise = items, delivery_fee_paise = fee, total_paise = items + fee where id = ord;
  p := payments.start(best, 'b2c_order', ord, items + fee, pay_method);
  update b2c.orders set payment_id = (p ->> 'id')::uuid where id = ord;
  return jsonb_build_object('order', ord, 'items_paise', items, 'delivery_fee_paise', fee, 'total_paise', items + fee, 'payment', p);
end $$;

create or replace function b2c.pick(ord uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(serials, '{}')) x); l record; x text;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Order not found'; end if;
  if o.status <> 'accepted' then raise exception 'Accept the order first (it is %)', o.status; end if;
  if coalesce(array_length(ps, 1), 0) <> (select count(*) from b2c.order_lines where order_id = ord and sku_id is not null) then raise exception 'Scan one piece for each brand item'; end if;
  if coalesce((select string_agg(sku_id::text, ',' order by sku_id::text) from b2c.order_lines where order_id = ord and sku_id is not null), '')
     <> coalesce((select string_agg(coalesce(inventory.piece_sku(y)::text, '?'), ',' order by coalesce(inventory.piece_sku(y)::text, '?')) from unnest(ps) y), '') then
    raise exception 'The scanned pieces do not match the order (size or colour)';
  end if;
  if cardinality(ps) > 0 then perform inventory.pick_pieces(o.shop_id, ps); end if;
  for l in select own_item_id from b2c.order_lines where order_id = ord and own_item_id is not null loop
    perform catalog.move_own_stock(l.own_item_id, -1, 'sold online', 'b2c.orders:' || ord);
  end loop;
  foreach x in array ps loop
    update b2c.order_lines set piece_serial = x where id = (select id from b2c.order_lines where order_id = ord and sku_id = inventory.piece_sku(x) and piece_serial is null limit 1);
  end loop;
  update b2c.orders set status = 'packed', packed_at = now() where id = ord;
end $$;

create or replace function b2c.deliver(ord uuid, code text, door_returns uuid[] default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; back uuid[] := coalesce(door_returns, '{}'); bad uuid; l record; info jsonb; g jsonb; sel jsonb; refund bigint := 0; inv text;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not (identity.can_act(o.shop_id, array['franchisee_owner', 'cashier', 'delivery_boy']) and o.delivery_by = 'own'
                          or o.rider_org is not null and identity.can_act(o.rider_org, array['rider'])) then raise exception 'Order not found'; end if;
  if o.status <> 'out_for_delivery' then raise exception 'This order is %', o.status; end if;
  if trim(coalesce(code, '')) <> o.otp then raise exception 'Wrong code — ask the customer for the 4-digit code in their app'; end if;
  select x into bad from unnest(back) x where not exists (select 1 from b2c.order_lines where id = x and order_id = ord)
     or (select own_item_id from b2c.order_lines where id = x) is not null
     or not coalesce((catalog.sku_return_rules((select sku_id from b2c.order_lines where id = x)) ->> 'try_and_buy')::boolean, false) limit 1;
  if bad is not null then raise exception 'Only Try and Buy items of this order can be handed back at the door'; end if;
  if cardinality(back) > 0 then
    perform inventory.unsell(o.shop_id, array(select piece_serial from b2c.order_lines where id = any (back)));
    update b2c.order_lines set returned = 'at_door' where id = any (back);
    refund := b2c.refund_lines(ord, back, 'Try and Buy: returned at the door', 'b2c-door:' || ord);
  end if;
  -- GST invoice for what the customer kept, in the shop's name (one series with the shop's POS bills).
  if exists (select 1 from b2c.order_lines where order_id = ord and returned is null) then
    select jsonb_build_object('name', coalesce(k.details ->> 'legal_name', so.name), 'trade_name', so.name, 'gstin', k.details ->> 'gstin',
                              'address', k.details ->> 'address', 'state_code', left(k.details ->> 'gstin', 2)) into sel
      from identity.organisations so left join lateral (select details from identity.kyc_applications where org_id = so.id and status = 'approved' order by decided_at desc limit 1) k on true
     where so.id = o.shop_id;
    for l in select * from b2c.order_lines where order_id = ord and returned is null loop
      info := case when l.own_item_id is not null then catalog.own_item_brief(l.own_item_id) else catalog.sku_sale_info(l.sku_id) end;
      g := pos.gst_split(l.price_paise, (info ->> 'gst_bps')::int);
      update b2c.order_lines set hsn = info ->> 'hsn', gst_bps = (info ->> 'gst_bps')::int, taxable_paise = (g ->> 'taxable')::bigint,
        cgst_paise = (g ->> 'cgst')::bigint, sgst_paise = (g ->> 'sgst')::bigint where id = l.id;
    end loop;
    inv := pos.next_number(o.shop_id, 'INV');
  end if;
  update b2c.orders set status = case when inv is null then 'returned' else 'delivered' end, delivered_at = now(), invoice_no = inv, seller = sel where id = ord;
  return jsonb_build_object('invoice_no', inv, 'refund_paise', refund, 'returned_at_door', cardinality(back));
end $$;

create or replace function b2c.request_return(ord uuid, lines uuid[], reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; rid uuid; t jsonb := b2c.terms(); ls uuid[] := array(select distinct x from unnest(coalesce(lines, '{}')) x);
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.customer_id <> auth.uid() then raise exception 'Order not found'; end if;
  if o.status <> 'delivered' then raise exception 'Only a delivered order can be returned'; end if;
  if now() > o.delivered_at + make_interval(hours => (t ->> 'return_hours')::int) then raise exception 'The % hour return window has closed', t ->> 'return_hours'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Tell us why you are returning it'; end if;
  if cardinality(ls) = 0 then raise exception 'Choose the items to return'; end if;
  if (select count(*) from b2c.order_lines where order_id = ord and id = any (ls) and returned is null) <> cardinality(ls) then raise exception 'An item is not on this order or already returned'; end if;
  if exists (select 1 from b2c.order_lines where id = any (ls) and (own_item_id is not null or not coalesce((catalog.sku_return_rules(sku_id) ->> 'returnable')::boolean, false))) then
    raise exception 'Some of these items cannot be returned (hygiene policy)';
  end if;
  if exists (select 1 from b2c.returns where order_id = ord and status in ('requested', 'approved', 'picked_up') and line_ids && ls) then raise exception 'A return for these items is already open'; end if;
  insert into b2c.returns (order_id, shop_id, customer_id, line_ids, reason, refund_paise, pickup_by)
    values (ord, o.shop_id, o.customer_id, ls, trim(reason), (select sum(price_paise) from b2c.order_lines where id = any (ls)), o.delivery_by) returning id into rid;
  return rid;
end $$;

create or replace function b2c.settle_due(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; t jsonb := b2c.terms(); kept bigint; kept_own bigint; cut bigint; svc bigint; fee bigint; rider bigint; n int := 0; lines jsonb; shop bigint;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can settle online orders'; end if;
  for o in select * from b2c.orders x where x.status in ('delivered', 'returned') and x.completed_at is null
             and x.delivered_at <= at - make_interval(hours => (t ->> 'return_hours')::int)
             and not exists (select 1 from b2c.returns r where r.order_id = x.id and r.status in ('requested', 'approved', 'picked_up')) for update loop
    kept := o.items_paise - o.returned_paise;
    kept_own := coalesce((select sum(price_paise) from b2c.order_lines where order_id = o.id and own_item_id is not null and returned is null), 0);
    cut := ((kept - kept_own) * (t ->> 'online_cut_bps')::bigint + 5000) / 10000;                 -- brand goods: QAPDA's cut
    svc := (kept_own * coalesce((t ->> 'own_service_bps')::bigint, 500) + 5000) / 10000;          -- own goods: service charge
    fee := coalesce(o.gateway_fee_paise, 0);
    shop := kept - cut - svc - fee;
    lines := jsonb_build_array();
    if kept > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', kept); end if;
    if cut > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut); end if;
    if svc > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_service_charge', 'side', 'credit', 'paise', svc); end if;
    if fee > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'credit', 'paise', fee); end if;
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

revoke execute on function catalog.own_item_brief(uuid), catalog.request_own_online(uuid, uuid, boolean), catalog.decide_own_online(uuid, boolean, text),
  b2c.nearby_own(double precision, double precision) from public;
grant execute on function catalog.request_own_online(uuid, uuid, boolean), catalog.decide_own_online(uuid, boolean, text) to authenticated;
grant execute on function b2c.nearby_own(double precision, double precision) to anon, authenticated;
grant execute on all functions in schema catalog, b2c to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('b2c.own_online', null, false, 'Shops list up to 25 own products online after QAPDA approval; 5% service charge');
