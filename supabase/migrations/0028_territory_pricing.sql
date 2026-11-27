-- 0028 Territories, QAPDA price rules and retailer negotiation (PRD 17.2–17.3, 19.6; decision 0023). Additive.
-- MONEY CODE: the replaced online settlement pays the shop as if brand goods sold at MRP (a QAPDA discount is funded from
-- QAPDA's cut), uses a shop's agreed cut, and posts the territory `referral_share` (core/ledger referralShare).
-- Separate fresh review before merge (CLAUDE.md rule 8).
--
-- Territories: QAPDA gives a shop a protected catchment (circle and/or PIN codes). Online orders from inside it go to that
-- home shop if it has every item; otherwise to the nearest shop with stock, and the home shop earns 3% of the brand goods
-- sold (from the fulfilling shop). Price rules: QAPDA lowers the selling price of brand goods (all / category / brand),
-- for a period; the POS and the customer app show it; online, QAPDA's cut funds it. Negotiation: a shop asks for a better
-- refill margin or a lower online cut; QAPDA accepts (applied from now), counters or rejects; all logged.

-- ---------------------------------------------------------------------------------------------------------
-- Territories
create table b2c.territories (
  org_id      uuid primary key references identity.organisations(id),
  lat         double precision not null,
  lng         double precision not null,
  radius_m    integer not null check (radius_m between 500 and 10000),
  pincodes    text[] not null default '{}',
  city_type   text not null default 'metro' check (city_type in ('metro', 'tier2', 'tier3')),
  set_by      uuid,
  set_at      timestamptz not null default now()
);
alter table b2c.territories enable row level security;
create policy territories_visible on b2c.territories for select to authenticated using (true);   -- QAPDA publishes the map (PRD 19.6)
grant select on b2c.territories to authenticated;
grant all on b2c.territories to service_role;
alter table b2c.orders add column home_shop_id uuid references identity.organisations(id);
alter table b2c.order_lines add column mrp_paise bigint;
alter table b2c.shop_profiles add column online_cut_bps integer check (online_cut_bps between 0 and 5000);   -- agreed cut, if negotiated

-- QAPDA sets a shop's territory; catchments may not overlap (overlaps are not sold, PRD 19.6).
create or replace function b2c.set_territory(shop uuid, lat double precision, lng double precision, radius_m int, city_type text default 'metro') returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff set territories'; end if;
  if (select kind from identity.organisations where id = shop) <> 'franchisee' then raise exception 'Territories are for shops'; end if;
  if exists (select 1 from b2c.territories t where t.org_id <> shop and b2c.distance_m(set_territory.lat, set_territory.lng, t.lat, t.lng) < t.radius_m + set_territory.radius_m) then
    raise exception 'This catchment overlaps another shop''s territory';
  end if;
  insert into b2c.territories (org_id, lat, lng, radius_m, city_type, set_by) values (shop, lat, lng, radius_m, city_type, auth.uid())
    on conflict (org_id) do update set lat = excluded.lat, lng = excluded.lng, radius_m = excluded.radius_m, city_type = excluded.city_type, set_by = excluded.set_by, set_at = now();
  perform identity.audit(shop, 'territory_set', 'b2c.territories:' || shop, null, jsonb_build_object('radius_m', radius_m, 'city_type', city_type));
end $$;

-- The home shop for an address: the territory containing it.
create or replace function b2c.home_shop(lat double precision, lng double precision) returns uuid
language sql stable security definer set search_path = '' as $$
  select org_id from b2c.territories t where b2c.distance_m(home_shop.lat, home_shop.lng, t.lat, t.lng) <= t.radius_m
   order by b2c.distance_m(home_shop.lat, home_shop.lng, t.lat, t.lng) limit 1
$$;

-- ---------------------------------------------------------------------------------------------------------
-- QAPDA price rules (brand goods): a discount off MRP for everything, a category or a brand, for a period.
create table catalog.price_rules (
  id           uuid primary key default gen_random_uuid(),
  name         text not null,
  scope        text not null check (scope in ('all', 'category', 'brand')),
  scope_ref    text not null default '',
  discount_bps integer not null check (discount_bps between 1 and 9000),
  starts_at    timestamptz not null default now(),
  ends_at      timestamptz,
  created_by   uuid,
  created_at   timestamptz not null default now(),
  stopped_at   timestamptz
);
alter table catalog.price_rules enable row level security;
create policy price_rules_visible on catalog.price_rules for select to authenticated using (true);   -- shops see campaigns before they start
grant select on catalog.price_rules to authenticated;
grant all on catalog.price_rules to service_role;

-- QAPDA's selling price now: MRP less the biggest discount in force (never above MRP; the brand rate is never cut — the
-- brand is paid its full rate at day 30 whatever the selling price).
create or replace function catalog.selling_price(sku uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select k.mrp_paise - (k.mrp_paise * coalesce((select max(r.discount_bps) from catalog.price_rules r
           where r.stopped_at is null and r.starts_at <= now() and (r.ends_at is null or r.ends_at > now())
             and (r.scope = 'all' or r.scope = 'category' and lower(r.scope_ref) = lower(coalesce(p.category, ''))
                  or r.scope = 'brand' and r.scope_ref = k.org_id::text)), 0) + 5000) / 10000
    from catalog.skus k join catalog.products p on p.id = k.product_id where k.id = sku
$$;

create or replace function catalog.set_price_rule(rule_name text, rule_scope text, ref text, bps int, starts timestamptz, ends timestamptz) returns uuid
language plpgsql security definer set search_path = '' as $$
declare id uuid;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff set prices'; end if;
  if coalesce(trim(rule_name), '') = '' then raise exception 'Name the offer'; end if;
  if rule_scope not in ('all', 'category', 'brand') then raise exception 'Choose all, a category or a brand'; end if;
  if bps is null or bps < 1 or bps > 9000 then raise exception 'Discount must be between 0.01%% and 90%%'; end if;
  if ends is not null and ends <= coalesce(starts, now()) then raise exception 'The offer must end after it starts'; end if;
  insert into catalog.price_rules (name, scope, scope_ref, discount_bps, starts_at, ends_at, created_by)
    values (trim(rule_name), rule_scope, coalesce(trim(ref), ''), bps, coalesce(starts, now()), ends, auth.uid()) returning price_rules.id into id;
  perform identity.audit(null, 'price_rule_set', 'catalog.price_rules:' || id, null, jsonb_build_object('scope', rule_scope, 'ref', ref, 'bps', bps, 'starts', starts, 'ends', ends));
  return id;
end $$;

create or replace function catalog.stop_price_rule(rule uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff set prices'; end if;
  update catalog.price_rules set stopped_at = now() where id = rule and stopped_at is null;
  perform identity.audit(null, 'price_rule_stopped', 'catalog.price_rules:' || rule, null, null);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Negotiation (PRD 17.3): the shop asks; QAPDA accepts, counters or rejects; accepted terms apply from now.
create table orders.negotiations (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references identity.organisations(id),
  kind         text not null check (kind in ('refill_margin', 'online_cut')),
  asked_bps    integer not null,
  current_bps  integer,
  reason       text,
  status       text not null default 'open' check (status in ('open', 'accepted', 'countered', 'rejected', 'withdrawn')),
  final_bps    integer,
  note         text,
  created_at   timestamptz not null default now(),
  decided_by uuid, decided_at timestamptz
);
alter table orders.negotiations enable row level security;
create policy negotiations_visible on orders.negotiations for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on orders.negotiations to authenticated;
grant all on orders.negotiations to service_role;

create or replace function orders.ask_terms(shop uuid, what text, bps int, why text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare id uuid; cur int;
begin
  if not config.switch_on('orders.negotiation') then raise exception 'Requests are not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner can ask'; end if;
  if what = 'refill_margin' then
    if bps < 2000 or bps > 9000 then raise exception 'Refill margin can be asked between 20%% and 90%%'; end if;
    cur := (select m.bps from catalog.refill_margin(shop, (franchise.fee_state(shop) ->> 'tier_id')::uuid, null, null) m);
  elsif what = 'online_cut' then
    if bps < 0 or bps > 5000 then raise exception 'Online cut can be asked between 0%% and 50%%'; end if;
    cur := coalesce((select online_cut_bps from b2c.shop_profiles where org_id = shop), (b2c.terms() ->> 'online_cut_bps')::int);
  else raise exception 'Ask about the refill margin or the online cut'; end if;
  if exists (select 1 from orders.negotiations where org_id = shop and kind = what and status = 'open') then raise exception 'A request is already open'; end if;
  insert into orders.negotiations (org_id, kind, asked_bps, current_bps, reason) values (shop, what, bps, cur, nullif(trim(why), '')) returning negotiations.id into id;
  return id;
end $$;

create or replace function orders.decide_terms(req uuid, decision text, final_bps int, reason_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare n orders.negotiations; v int;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff decide'; end if;
  select * into n from orders.negotiations where id = req for update;
  if n.id is null or n.status <> 'open' then raise exception 'Request not open'; end if;
  if decision not in ('accept', 'counter', 'reject') then raise exception 'Accept, counter or reject'; end if;
  if decision = 'reject' and coalesce(trim(reason_text), '') = '' then raise exception 'Give the shop a reason'; end if;
  v := case decision when 'accept' then n.asked_bps when 'counter' then final_bps end;
  if decision = 'counter' and v is null then raise exception 'Enter the counter-offer'; end if;
  if v is not null then
    if n.kind = 'refill_margin' then perform catalog.set_refill_margin('retailer', n.org_id::text, v, coalesce(reason_text, 'Negotiated'));
    else update b2c.shop_profiles set online_cut_bps = v where org_id = n.org_id;
         if not found then raise exception 'The shop has not set up online selling yet'; end if;
    end if;
  end if;
  update orders.negotiations set status = case decision when 'accept' then 'accepted' when 'counter' then 'countered' else 'rejected' end,
    final_bps = v, note = nullif(trim(reason_text), ''), decided_by = auth.uid(), decided_at = now() where id = req;
  perform identity.audit(n.org_id, 'terms_' || decision, 'orders.negotiations:' || req, jsonb_build_object('current_bps', n.current_bps),
    jsonb_build_object('kind', n.kind, 'asked_bps', n.asked_bps, 'final_bps', v));
end $$;

-- Replaced functions: prices come from catalog.selling_price; orders route by territory; settlement as above.
create or replace function catalog.sku_sale_info(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'code', s.code, 'brand_id', s.org_id, 'label', concat_ws(' · ', p.name, s.colour, s.size),
                            'hsn', p.hsn, 'gst_bps', p.gst_bps, 'mrp_paise', s.mrp_paise, 'price_paise', catalog.selling_price(s.id))
    from catalog.skus s join catalog.products p on p.id = s.product_id where s.id = sku
$$;

create or replace function catalog.sku_for_order(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', k.id, 'label', concat_ws(' · ', p.name, k.colour, k.size), 'price_paise', catalog.selling_price(k.id), 'mrp_paise', k.mrp_paise,
                            'sellable', k.mrp_status = 'approved' and p.status = 'live')
    from catalog.skus k join catalog.products p on p.id = k.product_id where k.id = sku
$$;

create or replace function catalog.customer_catalog(stock jsonb) returns jsonb
language sql stable security definer set search_path = '' as $$
  with st as (select key::uuid sku_id, value::int n from jsonb_each_text(stock)),
  skus as (
    select k.product_id, jsonb_agg(jsonb_build_object('sku_id', k.id, 'colour', k.colour, 'size', k.size, 'price_paise', catalog.selling_price(k.id), 'mrp_paise', k.mrp_paise,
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

create or replace function b2c.place_order(lines jsonb, address text, lat double precision, lng double precision, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare shop record; ord uuid; items bigint := 0; fee bigint; l jsonb; k jsonb; i int; p jsonb; phone text; best uuid; dist int; own_shop uuid; oi jsonb; home uuid;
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
  for shop in
    select s.org_id, b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) d from b2c.shop_profiles s join identity.organisations o on o.id = s.org_id
     where s.online and o.status = 'approved' and b2c.distance_m(place_order.lat, place_order.lng, s.lat, s.lng) <= s.radius_m
       and (own_shop is null or s.org_id = own_shop) order by (s.org_id = home) desc, 2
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
    shop := kept - cut - svc - fee;
    lines := jsonb_build_array();
    if kept > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', kept); end if;
    if cut > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut);
    elsif cut < 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'debit', 'paise', -cut); end if;
    if svc > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_service_charge', 'side', 'credit', 'paise', svc); end if;
    if fee > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'credit', 'paise', fee); end if;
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
revoke execute on function b2c.set_territory(uuid, double precision, double precision, int, text), b2c.home_shop(double precision, double precision),
  catalog.selling_price(uuid), catalog.set_price_rule(text, text, text, int, timestamptz, timestamptz), catalog.stop_price_rule(uuid),
  orders.ask_terms(uuid, text, int, text), orders.decide_terms(uuid, text, int, text) from public;
grant execute on function b2c.set_territory(uuid, double precision, double precision, int, text), catalog.set_price_rule(text, text, text, int, timestamptz, timestamptz),
  catalog.stop_price_rule(uuid), orders.ask_terms(uuid, text, int, text), orders.decide_terms(uuid, text, int, text) to authenticated;
grant execute on all functions in schema catalog, b2c, orders to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('orders.negotiation', null, false, 'Store OS: ask QAPDA for a better refill margin or a lower online cut; Admin decides');
