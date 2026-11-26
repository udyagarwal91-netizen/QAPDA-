-- 0023 Online orders: customer app, shop fulfilment, delivery by the shop's own boy or the QAPDA fleet (PRD 5, 6, 16.4,
-- 17.3, 19.1, 20.2–20.4; decision 0018). Additive.
-- MONEY CODE: a paid order posts `customer_payment`; after the return window `online_sale` and `delivery_fee`; a
-- cancelled paid order posts a `reversal` (refund) (core/ledger postings.ts). Separate fresh review before merge.
--
-- The customer shares a location; the app shows brand goods in stock at online shops within their delivery radius, at
-- QAPDA's price (MRP). One order goes to the nearest shop that has every item. The customer pays through the gateway
-- (no cash on delivery, PRD 5.3). The shop accepts, picks each piece by scanning it, and delivers with its own boy or a
-- QAPDA rider (who scans the pieces at pickup). The customer gives a 4-digit code at the door. 12 hours after delivery
-- (the standard return window, PRD 20.4) the money settles: QAPDA keeps its cut and the gateway fee, the shop is credited
-- the rest, and the delivery fee goes to the shop (own boy) or to QAPDA and the rider.

-- ---------------------------------------------------------------------------------------------------------
-- Identity: QAPDA riders (one organisation per rider, so each has a payable account) and their role.
alter table identity.organisations drop constraint organisations_kind_check;
alter table identity.organisations add constraint organisations_kind_check check (kind in ('qapda', 'brand', 'franchisee', 'rider'));
alter table identity.memberships drop constraint memberships_role_check;
alter table identity.memberships add constraint memberships_role_check check (role in (
  'qapda_admin', 'qapda_ops', 'brand_owner', 'catalog_manager', 'packing', 'accounts', 'returns_desk',
  'franchisee_owner', 'cashier', 'delivery_boy', 'rider'));

-- ---------------------------------------------------------------------------------------------------------
create schema if not exists b2c;
grant usage on schema b2c to anon, authenticated, service_role;

create table b2c.shop_profiles (
  org_id        uuid primary key references identity.organisations(id),
  lat           double precision not null check (lat between -90 and 90),
  lng           double precision not null check (lng between -180 and 180),
  pincode       text check (pincode ~ '^[1-9][0-9]{5}$'),
  radius_m      integer not null default 5000 check (radius_m between 500 and 20000),
  online        boolean not null default false,
  own_delivery  boolean not null default true,
  updated_at    timestamptz not null default now()
);
create table b2c.orders (
  id                 uuid primary key default gen_random_uuid(),
  customer_id        uuid not null,                                   -- the customer's login
  customer_phone     text,
  shop_id            uuid not null references identity.organisations(id),
  status             text not null default 'awaiting_payment' check (status in
                       ('awaiting_payment', 'placed', 'accepted', 'packed', 'ready_for_pickup', 'out_for_delivery', 'delivered', 'completed', 'cancelled')),
  items_paise        bigint not null,
  delivery_fee_paise bigint not null,
  total_paise        bigint not null,
  gateway_fee_paise  bigint,
  address            text not null,
  lat                double precision not null,
  lng                double precision not null,
  distance_m         integer,
  otp                text not null,                                   -- given by the customer at the door
  delivery_by        text check (delivery_by in ('own', 'qapda')),
  rider_org          uuid references identity.organisations(id),
  payment_id         uuid,
  created_at         timestamptz not null default now(),
  paid_at            timestamptz, accepted_at timestamptz, packed_at timestamptz, picked_at timestamptz,
  delivered_at       timestamptz, completed_at timestamptz, cancelled_at timestamptz, cancel_reason text
);
create index b2c_orders_shop on b2c.orders (shop_id, status, created_at desc);
create index b2c_orders_customer on b2c.orders (customer_id, created_at desc);
create table b2c.order_lines (
  id            uuid primary key default gen_random_uuid(),
  order_id      uuid not null references b2c.orders(id),
  sku_id        uuid not null references catalog.skus(id),
  label         text not null,
  price_paise   bigint not null,
  piece_serial  text                                                   -- the piece picked by the shop
);
create index b2c_lines_order on b2c.order_lines (order_id);

alter table b2c.shop_profiles enable row level security;
alter table b2c.orders enable row level security;
alter table b2c.order_lines enable row level security;
create policy shop_profiles_visible on b2c.shop_profiles for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy b2c_orders_visible on b2c.orders for select to authenticated
  using (customer_id = auth.uid() or identity.is_qapda_staff() or shop_id = any (identity.my_org_ids()) or rider_org = any (identity.my_org_ids()));
create policy b2c_lines_visible on b2c.order_lines for select to authenticated
  using (exists (select 1 from b2c.orders o where o.id = order_id and (o.customer_id = auth.uid() or identity.is_qapda_staff()
         or o.shop_id = any (identity.my_org_ids()) or o.rider_org = any (identity.my_org_ids()))));
grant select on b2c.shop_profiles, b2c.orders, b2c.order_lines to authenticated;
grant all on all tables in schema b2c to service_role;

-- Settings with the PRD's defaults until QAPDA sets them: online cut 15% (OPEN-QUESTIONS #3), delivery fee by price slab,
-- rider earning per delivery.
create or replace function b2c.terms() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select value from config.settings where key = 'b2c_terms'),
    '{"online_cut_bps": 1500, "return_hours": 12, "rider_paise": 3000,
      "delivery_slabs": [{"below_paise": 50000, "fee_paise": 4000}, {"below_paise": 100000, "fee_paise": 2000}, {"below_paise": null, "fee_paise": 0}]}'::jsonb)
$$;
create or replace function b2c.delivery_fee(items bigint) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce((select (s ->> 'fee_paise')::bigint from jsonb_array_elements(b2c.terms() -> 'delivery_slabs') with ordinality t(s, n)
                    where s ->> 'below_paise' is null or items < (s ->> 'below_paise')::bigint order by n limit 1), 0)
$$;

-- Straight-line distance in metres (maps routing plugs in later).
create or replace function b2c.distance_m(lat1 double precision, lng1 double precision, lat2 double precision, lng2 double precision) returns integer
language sql immutable set search_path = '' as $$
  select round(2 * 6371000 * asin(sqrt(power(sin(radians(lat2 - lat1) / 2), 2) + cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2))))::int
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Inventory and catalog helpers for the customer catalogue and picking.
-- In-stock brand pieces per SKU at a shop (received or past day 30, not sold).
create or replace function inventory.shop_sku_counts(shop uuid) returns table (sku_id uuid, n integer)
language sql stable security definer set search_path = '' as $$
  select sku_id, count(*)::int from inventory.pieces where holder_org_id = shop and status in ('received', 'closed') group by sku_id
$$;

-- Pick: the scanned pieces become sold to an online order (PRD 16.4). Returns the SKU of each.
create or replace function inventory.pick_pieces(shop uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from inventory.pieces where serial = any (serials) order by serial for update;
  if (select count(*) from inventory.pieces where serial = any (serials) and holder_org_id = shop and status in ('received', 'closed'))
     <> coalesce(array_length(serials, 1), 0) then raise exception 'A piece is not in your stock'; end if;
  insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    select serial, shop, auth.uid(), 'pick', 'accepted', status, 'store-os', now() from inventory.pieces where serial = any (serials);
  update inventory.pieces set status = 'sold' where serial = any (serials);
end $$;

create or replace function inventory.piece_sku(piece text) returns uuid
language sql stable security definer set search_path = '' as $$ select sku_id from inventory.pieces where serial = piece $$;

-- ---------------------------------------------------------------------------------------------------------
-- The shop's online settings (owner): location (from the phone's GPS), online on/off, own delivery boy.
create or replace function b2c.set_shop(shop uuid, lat double precision, lng double precision, pincode text, online boolean, own_delivery boolean, radius_m int default 5000)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not config.switch_on('b2c.orders') then raise exception 'Online selling is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner can change online settings'; end if;
  insert into b2c.shop_profiles (org_id, lat, lng, pincode, radius_m, online, own_delivery) values (shop, lat, lng, nullif(pincode, ''), radius_m, online, own_delivery)
    on conflict (org_id) do update set lat = excluded.lat, lng = excluded.lng, pincode = excluded.pincode, radius_m = excluded.radius_m,
      online = excluded.online, own_delivery = excluded.own_delivery, updated_at = now();
  perform identity.audit(shop, 'online_settings', 'b2c.shop_profiles:' || shop, null, jsonb_build_object('online', online, 'own_delivery', own_delivery));
end $$;

-- Catalog: the customer catalogue from stock counts {sku_id: n} — live brand products with every approved size (PRD 5.1).
create or replace function catalog.customer_catalog(stock jsonb) returns jsonb
language sql stable security definer set search_path = '' as $$
  with st as (select key::uuid sku_id, value::int n from jsonb_each_text(stock)),
  skus as (
    select k.product_id, jsonb_agg(jsonb_build_object('sku_id', k.id, 'colour', k.colour, 'size', k.size, 'price_paise', k.mrp_paise, 'mrp_paise', k.mrp_paise,
             'in_stock', coalesce(st.n, 0)) order by k.colour, k.size) list, sum(coalesce(st.n, 0)) total
      from catalog.skus k left join st on st.sku_id = k.id
     where k.mrp_status = 'approved' and k.product_id in (select k2.product_id from catalog.skus k2 join st s2 on s2.sku_id = k2.id where s2.n > 0)
     group by k.product_id)
  select coalesce(jsonb_agg(jsonb_build_object('product_id', p.id, 'name', p.name, 'brand', o.name, 'category', p.category,
           'image', (select i.path from catalog.images i where i.product_id = p.id order by i.position limit 1),
           'skus', s.list, 'in_stock', s.total > 0) order by s.total desc, p.name), '[]'::jsonb)
    from skus s join catalog.products p on p.id = s.product_id join identity.organisations o on o.id = p.org_id
   where p.status = 'live' and p.ownership = 'brand'
$$;

-- Catalog: one SKU as an online order line (label, QAPDA price = MRP, sellable).
create or replace function catalog.sku_for_order(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', k.id, 'label', concat_ws(' · ', p.name, k.colour, k.size), 'price_paise', k.mrp_paise,
                            'sellable', k.mrp_status = 'approved' and p.status = 'live')
    from catalog.skus k join catalog.products p on p.id = k.product_id where k.id = sku
$$;
revoke execute on function catalog.customer_catalog(jsonb), catalog.sku_for_order(uuid) from public;
grant execute on function catalog.customer_catalog(jsonb), catalog.sku_for_order(uuid) to service_role;

-- What a customer at (lat, lng) can buy: brand goods in stock at online shops in range (PRD 5.1).
create or replace function b2c.nearby(lat double precision, lng double precision) returns jsonb
language sql stable security definer set search_path = '' as $$
  select catalog.customer_catalog(coalesce((
    select jsonb_object_agg(sku_id, n) from (
      select c.sku_id, sum(c.n)::int n from b2c.shop_profiles s join identity.organisations o on o.id = s.org_id,
             lateral inventory.shop_sku_counts(s.org_id) c
       where s.online and o.status = 'approved' and b2c.distance_m(nearby.lat, nearby.lng, s.lat, s.lng) <= s.radius_m group by c.sku_id) x), '{}'::jsonb))
$$;

-- Place an order: nearest online shop in range with every item; customer pays through the gateway. lines: [{sku_id, qty}].
create or replace function b2c.place_order(lines jsonb, address text, lat double precision, lng double precision, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare shop record; ord uuid; items bigint := 0; fee bigint; l jsonb; k jsonb; i int; p jsonb; phone text; best uuid; dist int;
begin
  if not config.switch_on('b2c.orders') then raise exception 'Online ordering is not open yet'; end if;
  if auth.uid() is null then raise exception 'Log in with your mobile number to order'; end if;
  if pay_method not in ('upi', 'card') then raise exception 'Choose UPI or card'; end if;
  if coalesce(length(trim(address)), 0) < 8 then raise exception 'Enter the delivery address'; end if;
  if jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'Your cart is empty'; end if;
  if (select sum((x ->> 'qty')::int) from jsonb_array_elements(lines) x) > 20 then raise exception 'At most 20 pieces in one order'; end if;
  -- Nearest online shop in range that has every item in the quantity asked (one shop per order).
  for shop in
    select s.org_id, b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) d from b2c.shop_profiles s join identity.organisations o on o.id = s.org_id
     where s.online and o.status = 'approved' and b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) <= s.radius_m order by 2
  loop
    if not exists (select 1 from jsonb_array_elements(lines) x
                    where coalesce((select c.n from inventory.shop_sku_counts(shop.org_id) c where c.sku_id = (x ->> 'sku_id')::uuid), 0)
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

-- Gateway confirmed the customer's money: post `customer_payment` (held until the return window closes).
create or replace function b2c.order_paid(ord uuid, payment uuid, amount bigint, fee bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.payment_id is distinct from payment then raise exception 'Order not found for this payment'; end if;
  if amount <> o.total_paise then raise exception 'Payment amount does not match the order'; end if;
  perform ledger.post_entry('customer_payment', 'b2c-pay:' || ord, now(), null, 'Online order', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', amount - fee),
    jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'debit', 'paise', fee),
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'credit', 'paise', amount)));
  if o.status = 'awaiting_payment' then update b2c.orders set status = 'placed', paid_at = now(), gateway_fee_paise = fee where id = ord; end if;
end $$;

-- Cancel before the pieces are picked (customer before the shop accepts; shop or QAPDA before packing): refund.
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
    -- Refund the customer in full (gateway refund plugs in here): reverse customer_payment.
    perform ledger.post_entry('reversal', 'b2c-refund:' || ord, now(), null, 'Online order cancelled — refund', jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.total_paise),
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', o.total_paise - coalesce(o.gateway_fee_paise, 0)),
      jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'credit', 'paise', coalesce(o.gateway_fee_paise, 0))));
  end if;
  update b2c.orders set status = 'cancelled', cancelled_at = now(), cancel_reason = coalesce(nullif(trim(reason), ''), 'Cancelled') where id = ord;
end $$;

-- Shop accepts.
create or replace function b2c.accept(ord uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Order not found'; end if;
  if o.status <> 'placed' then raise exception 'This order is %', o.status; end if;
  update b2c.orders set status = 'accepted', accepted_at = now() where id = ord;
end $$;

-- Shop picks: one scanned piece per line, matching each line's size and colour (PRD 16.4).
create or replace function b2c.pick(ord uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(serials, '{}')) x); l record; x text;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Order not found'; end if;
  if o.status <> 'accepted' then raise exception 'Accept the order first (it is %)', o.status; end if;
  if coalesce(array_length(ps, 1), 0) <> (select count(*) from b2c.order_lines where order_id = ord) then raise exception 'Scan one piece for each item'; end if;
  if (select string_agg(sku_id::text, ',' order by sku_id::text) from b2c.order_lines where order_id = ord)
     <> (select string_agg(coalesce(inventory.piece_sku(y)::text, '?'), ',' order by coalesce(inventory.piece_sku(y)::text, '?')) from unnest(ps) y) then
    raise exception 'The scanned pieces do not match the order (size or colour)';
  end if;
  perform inventory.pick_pieces(o.shop_id, ps);
  foreach x in array ps loop
    update b2c.order_lines set piece_serial = x where id = (select id from b2c.order_lines where order_id = ord and sku_id = inventory.piece_sku(x) and piece_serial is null limit 1);
  end loop;
  update b2c.orders set status = 'packed', packed_at = now() where id = ord;
end $$;

-- Handover: the shop's own boy takes it, or a QAPDA rider is called.
create or replace function b2c.handover(ord uuid, by_whom text) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier', 'delivery_boy']) then raise exception 'Order not found'; end if;
  if o.status <> 'packed' then raise exception 'Pack the order first (it is %)', o.status; end if;
  if by_whom = 'own' then update b2c.orders set status = 'out_for_delivery', delivery_by = 'own', picked_at = now() where id = ord;
  elsif by_whom = 'qapda' then update b2c.orders set status = 'ready_for_pickup', delivery_by = 'qapda' where id = ord;
  else raise exception 'Choose your delivery boy or a QAPDA rider'; end if;
end $$;

-- Riders: orders waiting for a rider (nearest first to where the rider is), accept, pick up (scan), deliver.
create or replace function b2c.rider_jobs(rider uuid, lat double precision, lng double precision) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not identity.can_act(rider, array['rider']) then raise exception 'Only QAPDA riders'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('order', o.id, 'shop', so.name, 'shop_distance_m', b2c.distance_m(rider_jobs.lat, rider_jobs.lng, s.lat, s.lng),
                    'trip_m', o.distance_m, 'items', (select count(*) from b2c.order_lines where order_id = o.id), 'earning_paise', (b2c.terms() ->> 'rider_paise')::bigint)
                    order by b2c.distance_m(rider_jobs.lat, rider_jobs.lng, s.lat, s.lng))
                    from b2c.orders o join b2c.shop_profiles s on s.org_id = o.shop_id join identity.organisations so on so.id = o.shop_id
                   where o.status = 'ready_for_pickup' and o.rider_org is null), '[]'::jsonb);
end $$;

create or replace function b2c.rider_accept(rider uuid, ord uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  if not identity.can_act(rider, array['rider']) then raise exception 'Only QAPDA riders'; end if;
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.status <> 'ready_for_pickup' or o.rider_org is not null then raise exception 'Another rider took this order'; end if;
  update b2c.orders set rider_org = rider where id = ord;
  return (select jsonb_build_object('shop', so.name, 'shop_address', (select k.details ->> 'address' from identity.kyc_applications k where k.org_id = so.id and k.status = 'approved' order by k.decided_at desc limit 1),
          'drop_address', o.address) from identity.organisations so where so.id = o.shop_id);
end $$;

-- The rider scans the pieces at pickup: they must be exactly the order's pieces (PRD 16.4).
create or replace function b2c.rider_pickup(rider uuid, ord uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(serials, '{}')) x);
begin
  if not identity.can_act(rider, array['rider']) then raise exception 'Only QAPDA riders'; end if;
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.rider_org is distinct from rider or o.status <> 'ready_for_pickup' then raise exception 'Order not found'; end if;
  if (select string_agg(piece_serial, ',' order by piece_serial) from b2c.order_lines where order_id = ord)
     <> (select string_agg(y, ',' order by y) from unnest(ps) y) then raise exception 'These are not the pieces of this order — check with the shop'; end if;
  update b2c.orders set status = 'out_for_delivery', picked_at = now() where id = ord;
end $$;

-- Delivered: the customer's 4-digit code, entered by the shop's boy / staff or the rider.
create or replace function b2c.deliver(ord uuid, code text) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not (identity.can_act(o.shop_id, array['franchisee_owner', 'cashier', 'delivery_boy']) and o.delivery_by = 'own'
                          or o.rider_org is not null and identity.can_act(o.rider_org, array['rider'])) then raise exception 'Order not found'; end if;
  if o.status <> 'out_for_delivery' then raise exception 'This order is %', o.status; end if;
  if trim(coalesce(code, '')) <> o.otp then raise exception 'Wrong code — ask the customer for the 4-digit code in their app'; end if;
  update b2c.orders set status = 'delivered', delivered_at = now() where id = ord;
end $$;

-- After the return window: settle (core/ledger onlineSale + deliveryFee). Run hourly by the scheduler or by staff.
create or replace function b2c.settle_due(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; t jsonb := b2c.terms(); cut bigint; fee bigint; rider bigint; n int := 0; lines jsonb;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can settle online orders'; end if;
  for o in select * from b2c.orders where status = 'delivered' and delivered_at <= at - make_interval(hours => (t ->> 'return_hours')::int) for update loop
    cut := (o.items_paise * (t ->> 'online_cut_bps')::bigint + 5000) / 10000;
    fee := coalesce(o.gateway_fee_paise, 0);
    perform ledger.post_entry('online_sale', 'b2c-sale:' || o.id, at, null, 'Online sale', jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.items_paise),
      jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut),
      jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'credit', 'paise', fee),
      jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', o.items_paise - cut - fee)));
    if o.delivery_by = 'own' and o.delivery_fee_paise > 0 then
      perform ledger.post_entry('delivery_fee', 'b2c-delivery:' || o.id, at, null, 'Delivery fee — own boy', jsonb_build_array(
        jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.delivery_fee_paise),
        jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', o.delivery_fee_paise)));
    elsif o.delivery_by = 'qapda' then
      -- The rider earns the per-delivery amount; QAPDA keeps the rest of the fee, or tops it up from its delivery income.
      rider := (t ->> 'rider_paise')::bigint;
      lines := jsonb_build_array(jsonb_build_object('org_id', o.rider_org, 'account', 'rider_payable', 'side', 'credit', 'paise', rider));
      if o.delivery_fee_paise > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.delivery_fee_paise); end if;
      if o.delivery_fee_paise > rider then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_delivery', 'side', 'credit', 'paise', o.delivery_fee_paise - rider);
      elsif o.delivery_fee_paise < rider then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_delivery', 'side', 'debit', 'paise', rider - o.delivery_fee_paise);
      end if;
      if rider > 0 then perform ledger.post_entry('delivery_fee', 'b2c-delivery:' || o.id, at, null, 'Delivery — QAPDA fleet', lines); end if;
    end if;
    update b2c.orders set status = 'completed', completed_at = at where id = o.id;
    n := n + 1;
  end loop;
  return n;
end $$;

-- QAPDA staff add a rider (one organisation per rider) and invite the rider's phone.
create or replace function b2c.add_rider(rider_name text, phone text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare org uuid; ph text := regexp_replace(coalesce(phone, ''), '\D', '', 'g');
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can add riders'; end if;
  if length(ph) = 10 then ph := '91' || ph; end if;
  if ph !~ '^91[6-9][0-9]{9}$' then raise exception 'Enter the rider''s 10-digit mobile number'; end if;
  if coalesce(length(trim(rider_name)), 0) < 2 then raise exception 'Enter the rider''s name'; end if;
  insert into identity.organisations (kind, name, status) values ('rider', trim(rider_name), 'approved') returning id into org;
  insert into identity.invitations (org_id, phone, role, invited_by) values (org, ph, 'rider', auth.uid());
  perform identity.audit(org, 'rider_added', 'identity.organisations:' || org, null, jsonb_build_object('phone', ph));
  return org;
end $$;

-- Rider earnings (what QAPDA owes the rider).
create or replace function b2c.rider_earnings(rider uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.can_act(rider, array['rider']) or identity.is_qapda_staff()) then raise exception 'Not allowed'; end if;
  return jsonb_build_object('balance_paise', ledger.balance(rider, 'rider_payable'),
    'deliveries', (select count(*) from b2c.orders where rider_org = rider and status in ('delivered', 'completed')));
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Payments: online orders; the customer plays the test gateway for their own order.
alter table payments.payments drop constraint payments_purpose_check;
alter table payments.payments add constraint payments_purpose_check check (purpose in ('pos_sale', 'refill', 'due', 'b2c_order'));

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
  end if;
end $$;

create or replace function payments.test_decide(payment uuid, paid boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  if payments.gateway() ->> 'mode' <> 'mock' then raise exception 'Test payments are switched off'; end if;
  select * into p from payments.payments where id = payment;
  if p.id is null or p.gateway <> 'mock'
     or not (identity.can_act(p.org_id, array['franchisee_owner', 'cashier']) and p.purpose <> 'b2c_order'
             or p.purpose = 'b2c_order' and p.created_by = auth.uid()) then raise exception 'Payment not found'; end if;
  if paid then perform payments.capture(payment, 'pay_test_' || replace(gen_random_uuid()::text, '-', ''));
  else perform payments.fail(payment, 'Test: payment failed'); end if;
end $$;

revoke execute on all functions in schema b2c from public;
revoke execute on function inventory.shop_sku_counts(uuid), inventory.pick_pieces(uuid, text[]), inventory.piece_sku(text) from public;
grant execute on function b2c.nearby(double precision, double precision), b2c.delivery_fee(bigint), b2c.terms() to anon, authenticated;
grant execute on function b2c.set_shop(uuid, double precision, double precision, text, boolean, boolean, int),
  b2c.place_order(jsonb, text, double precision, double precision, text), b2c.cancel(uuid, text), b2c.accept(uuid), b2c.pick(uuid, text[]),
  b2c.handover(uuid, text), b2c.rider_jobs(uuid, double precision, double precision), b2c.rider_accept(uuid, uuid), b2c.rider_pickup(uuid, uuid, text[]),
  b2c.deliver(uuid, text), b2c.settle_due(timestamptz), b2c.add_rider(text, text), b2c.rider_earnings(uuid) to authenticated;
grant execute on all functions in schema b2c, inventory, payments to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('b2c.orders', null, false, 'Customer app, shop online orders, delivery (own boy / QAPDA rider), online settlement');

-- Settle online orders hourly where the scheduler is available.
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('qapda-online-settle', '17 * * * *', 'select b2c.settle_due()');
  end if;
exception when others then raise notice 'Scheduler not set up here: %', sqlerrm;
end $$;
