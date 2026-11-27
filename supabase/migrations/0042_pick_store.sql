-- 0042 The customer can pick a specific nearby store (PRD 19.6: "If a customer deliberately picks a specific store from
-- 'nearby stores', that choice is respected"). Decision 0032. Additive. Posts no money (place_order only starts the payment).

-- Nearby online stores with distance and what they have in stock (count of pieces), for the customer to choose from.
create or replace function b2c.nearby_shops(lat double precision, lng double precision) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('shop_id', s.org_id, 'name', o.name, 'distance_m', b2c.distance_m(nearby_shops.lat, nearby_shops.lng, s.lat, s.lng),
           'pieces', coalesce((select sum(c.n) from inventory.shop_sku_counts(s.org_id) c), 0)) order by b2c.distance_m(nearby_shops.lat, nearby_shops.lng, s.lat, s.lng)), '[]'::jsonb)
    from b2c.shop_profiles s join identity.organisations o on o.id = s.org_id
   where s.online and o.status = 'approved' and b2c.distance_m(nearby_shops.lat, nearby_shops.lng, s.lat, s.lng) <= s.radius_m and config.switch_on('b2c.orders')
$$;

-- Same as 0028, but a store the customer picked is tried first (then the home shop, then the nearest with stock).
create or replace function b2c.place_order(lines jsonb, address text, lat double precision, lng double precision, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare pick uuid; shop record; ord uuid; items bigint := 0; fee bigint; l jsonb; k jsonb; i int; p jsonb; phone text; best uuid; dist int; own_shop uuid; oi jsonb; home uuid;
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
  -- Territory (PRD 19.6): the home franchisee whose protected catchment holds the address gets the order first if it has
  -- everything; otherwise the nearest online shop in range with everything (one shop per order). Own goods: only that shop.
  home := b2c.home_shop(place_order.lat, place_order.lng);
  pick := nullif(current_setting('qapda.pick_shop', true), '')::uuid;   -- the customer chose this store (PRD 19.6)
  for shop in
    select s.org_id, b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) d from b2c.shop_profiles s join identity.organisations o on o.id = s.org_id
     where s.online and o.status = 'approved' and b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) <= s.radius_m
       and (own_shop is null or s.org_id = own_shop) order by (s.org_id = pick) desc, (s.org_id = home) desc, 2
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
  update b2c.orders set home_shop_id = case when own_shop is null then home end where id = ord;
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
      insert into b2c.order_lines (order_id, sku_id, label, price_paise, mrp_paise) values (ord, (k ->> 'id')::uuid, k ->> 'label', (k ->> 'price_paise')::bigint, (k ->> 'mrp_paise')::bigint);
      items := items + (k ->> 'price_paise')::bigint;
    end loop;
  end loop;
  fee := b2c.delivery_fee(items);
  update b2c.orders set items_paise = items, delivery_fee_paise = fee, total_paise = items + fee where id = ord;
  p := payments.start(best, 'b2c_order', ord, items + fee, pay_method);
  update b2c.orders set payment_id = (p ->> 'id')::uuid where id = ord;
  return jsonb_build_object('order', ord, 'items_paise', items, 'delivery_fee_paise', fee, 'total_paise', items + fee, 'payment', p);
end $$;

-- Order from the store the customer picked. If that store does not have everything, the order is refused (the customer
-- chose it deliberately) rather than quietly sent elsewhere.
create or replace function b2c.place_order_at(shop uuid, lines jsonb, address text, lat double precision, lng double precision, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r jsonb;
begin
  if shop is null then raise exception 'Choose a store'; end if;
  perform set_config('qapda.pick_shop', shop::text, true);
  r := b2c.place_order(lines, address, lat, lng, pay_method);
  perform set_config('qapda.pick_shop', '', true);
  if (select shop_id from b2c.orders where id = (r ->> 'order')::uuid) <> shop then
    raise exception 'That store does not have all of these right now — remove some items or choose another store';
  end if;
  return r;
end $$;

grant execute on function b2c.nearby_shops(double precision, double precision) to anon, authenticated;
grant execute on function b2c.place_order_at(uuid, jsonb, text, double precision, double precision, text) to authenticated;
grant execute on all functions in schema b2c to service_role;
