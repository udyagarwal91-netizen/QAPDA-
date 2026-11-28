-- 0014 B2B orders: the franchisee's first order (specs/orders; PRD 15.3, 18.1, 23; decision 0010). Additive.
-- One multi-brand cart, one checkout, split into one sub-order per brand. Prices and box contents are locked on the
-- order. Brand stock is held when the order is placed. A first order moves no money: it is valued at MRP against the
-- fee-backed limit; brands are paid at day 30 (core/ledger pieceDay30Close, later).

create schema if not exists orders;

-- ---------------------------------------------------------------------------------------------------------
create table orders.b2b_orders (
  id               uuid primary key default gen_random_uuid(),
  org_id           uuid not null references identity.organisations(id),   -- the franchisee
  kind             text not null check (kind in ('first')),                -- refill and upgrade orders come later
  status           text not null default 'placed' check (status in ('placed', 'cancelled', 'closed')),
  total_mrp_paise  bigint not null check (total_mrp_paise > 0),
  limit_paise      bigint not null,                                        -- the limit when placed
  placed_by        uuid not null,
  placed_at        timestamptz not null default now(),
  cancelled_by     uuid,
  cancelled_at     timestamptz,
  cancel_reason    text
);
create index b2b_orders_org on orders.b2b_orders (org_id, placed_at desc);

create table orders.sub_orders (
  id                  uuid primary key default gen_random_uuid(),
  order_id            uuid not null references orders.b2b_orders(id),
  org_id              uuid not null references identity.organisations(id),  -- the brand
  franchisee_id       uuid not null references identity.organisations(id),
  status              text not null default 'placed' check (status in ('placed', 'packing', 'dispatched', 'received', 'cancelled')),
  total_mrp_paise     bigint not null,
  total_brand_paise   bigint not null,
  pieces              integer not null,
  created_at          timestamptz not null default now(),
  packing_started_at  timestamptz,
  cancelled_by        uuid,
  cancelled_at        timestamptz,
  cancel_reason       text
);
create index sub_orders_brand on orders.sub_orders (org_id, status, created_at);
create index sub_orders_franchisee on orders.sub_orders (franchisee_id, status);

-- One line per selling unit ordered. `contents` is one box: the packing instruction (PRD 15.3).
create table orders.order_lines (
  id               uuid primary key default gen_random_uuid(),
  sub_order_id     uuid not null references orders.sub_orders(id),
  org_id           uuid not null references identity.organisations(id),     -- the brand
  unit_id          uuid not null references catalog.selling_units(id),
  unit_code        text not null,
  unit_name        text,
  product_id       uuid not null references catalog.products(id),
  product_name     text not null,
  boxes            integer not null check (boxes > 0),
  pieces_per_box   integer not null check (pieces_per_box > 0),
  contents         jsonb not null,                                          -- [{sku_id, code, colour, size, qty}] per box
  box_mrp_paise    bigint not null,
  line_mrp_paise   bigint not null
);
create index order_lines_sub on orders.order_lines (sub_order_id);

-- SKU quantities with the MRP and brand rate locked at order time.
create table orders.line_skus (
  id                uuid primary key default gen_random_uuid(),
  line_id           uuid not null references orders.order_lines(id),
  sub_order_id      uuid not null references orders.sub_orders(id),
  org_id            uuid not null references identity.organisations(id),    -- the brand
  sku_id            uuid not null references catalog.skus(id),
  sku_code          text not null,
  qty               integer not null check (qty > 0),
  mrp_paise         bigint not null,
  brand_rate_paise  bigint not null
);
create index line_skus_sub on orders.line_skus (sub_order_id);

alter table orders.b2b_orders  enable row level security;
alter table orders.sub_orders  enable row level security;
alter table orders.order_lines enable row level security;
alter table orders.line_skus   enable row level security;
create policy orders_visible on orders.b2b_orders for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy sub_orders_visible on orders.sub_orders for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()) or franchisee_id = any (identity.my_org_ids()));
create policy lines_visible on orders.order_lines for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids())
         or exists (select 1 from orders.sub_orders s where s.id = order_lines.sub_order_id and s.franchisee_id = any (identity.my_org_ids())));
create policy line_skus_visible on orders.line_skus for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids())
         or exists (select 1 from orders.sub_orders s where s.id = line_skus.sub_order_id and s.franchisee_id = any (identity.my_org_ids())));
grant usage on schema orders to authenticated, service_role;
grant select on all tables in schema orders to authenticated;
grant all on all tables in schema orders to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Inventory owns pieces: the franchisee's stock on hand at MRP (received and not sold or returned; pieces past
-- day 30 are still on hand).
create or replace function inventory.stock_on_hand_mrp(franchisee uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(k.mrp_paise), 0)::bigint from inventory.pieces p join catalog.skus k on k.id = p.sku_id
  where p.holder_org_id = franchisee and p.status in ('received', 'closed')
$$;

-- Brands with live products, for the franchisee's catalogue (franchisees cannot read other organisations).
create or replace function catalog.live_brands() returns table (id uuid, name text)
language sql stable security definer set search_path = '' as $$
  select o.id, o.name from identity.organisations o
  where (identity.is_approved_franchisee() or identity.is_qapda_staff()) and o.kind = 'brand' and o.status = 'approved'
    and exists (select 1 from catalog.products p where p.org_id = o.id and p.status = 'live')
  order by o.name
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Is one box's contents allowed by the selling unit's rules (PRD 15.3)? Returns a plain reason, or null if fine.
-- contents: [{sku_id, qty}]. Catalog owns box rules. Mirrors core/orders checkBoxContents.
create or replace function catalog.box_problem(unit_id uuid, contents jsonb) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  u catalog.selling_units; p catalog.products; cr text; colourless boolean;
  r record; buckets jsonb := '{}'::jsonb; bucket text; total int := 0; n int; s text; want int; got int;
  colours text[]; locked text[];
begin
  select * into u from catalog.selling_units where id = unit_id;
  if u.id is null then return 'Unknown selling unit'; end if;
  select * into p from catalog.products where id = u.product_id;
  cr := case when p.has_colours then u.colour_rule else 'none' end;
  colourless := cr = 'none';
  if jsonb_typeof(contents) <> 'array' or jsonb_array_length(contents) = 0 then return 'The box is empty'; end if;
  for r in select (x ->> 'sku_id')::uuid sku, (x ->> 'qty')::int qty from jsonb_array_elements(contents) x loop
    if r.qty is null or r.qty <= 0 then return 'Quantities must be whole numbers above zero'; end if;
    if not exists (select 1 from catalog.skus k where k.id = r.sku and k.product_id = p.id and k.mrp_status = 'approved') then
      return 'A size or colour in this box is not available';
    end if;
    bucket := case when colourless then '-' else (select k.colour from catalog.skus k where k.id = r.sku) end;
    s := (select k.size from catalog.skus k where k.id = r.sku);
    buckets := jsonb_set(buckets, array[bucket], coalesce(buckets -> bucket, '{}'::jsonb) ||
               jsonb_build_object(s, coalesce((buckets -> bucket ->> s)::int, 0) + r.qty));
    total := total + r.qty;
  end loop;
  colours := array(select jsonb_object_keys(buckets));
  n := array_length(colours, 1);
  locked := coalesce(array(select jsonb_array_elements_text(u.rule_detail -> 'locked_colours')), '{}');

  if cr = 'buyer_picks_one' and n <> 1 then return 'Choose exactly one colour for this box'; end if;
  if cr = 'buyer_picks_several' and n < coalesce((u.rule_detail ->> 'min_colours')::int, 2) then
    return format('Choose at least %s colours', coalesce((u.rule_detail ->> 'min_colours')::int, 2));
  end if;
  if cr = 'brand_locks_set' and u.size_rule <> 'any_size_moq' and not (colours @> locked and locked @> colours) then
    return 'This box holds exactly the brand''s colour set';
  end if;
  if cr = 'brand_locks_set' and u.size_rule = 'any_size_moq' and not (locked @> colours) then
    return 'This box holds only the brand''s colours';
  end if;

  if u.size_rule = 'any_size_moq' then
    if total <> u.pieces_per_box then return format('This box holds exactly %s pieces', u.pieces_per_box); end if;
    return null;
  end if;
  foreach bucket in array colours loop
    if u.size_rule = 'brand_locks_ratio' then
      for s, want in select key, value::int from jsonb_each_text(coalesce(u.rule_detail -> 'ratio', '{}')) loop
        got := coalesce((buckets -> bucket ->> s)::int, 0);
        if got <> want then return format('Sizes must follow the brand''s ratio (%s × %s)', s, want); end if;
      end loop;
      if exists (select 1 from jsonb_object_keys(buckets -> bucket) k
                 where coalesce((u.rule_detail -> 'ratio' ->> k)::int, 0) = 0) then
        return 'A size outside the brand''s ratio is in the box';
      end if;
    else -- buyer_splits_total
      got := (select sum(value::int) from jsonb_each_text(buckets -> bucket));
      if got <> coalesce((u.rule_detail ->> 'per_colour')::int, 0) then
        return format('Allocate exactly %s pieces in each colour', coalesce((u.rule_detail ->> 'per_colour')::int, 0));
      end if;
    end if;
  end loop;
  return null;
end $$;


-- ---------------------------------------------------------------------------------------------------------
-- Catalog functions the orders module calls (walls between modules, CLAUDE.md rule 1).

-- A selling unit as an order needs it; available = live brand product of an approved brand.
create or replace function catalog.unit_for_order(unit uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('unit_id', u.id, 'code', u.code, 'name', u.name, 'product_id', p.id, 'product_name', p.name,
    'brand_id', p.org_id, 'available', p.status = 'live' and p.ownership = 'brand'
      and (select o.status from identity.organisations o where o.id = p.org_id) = 'approved')
  from catalog.selling_units u join catalog.products p on p.id = u.product_id where u.id = unit
$$;

-- Lock SKUs in a fixed order before taking stock, so two orders never deadlock or oversell (PRD 23).
create or replace function catalog.lock_skus(ids uuid[]) returns void
language sql security definer set search_path = '' as $$
  select 1 from catalog.skus where id = any (ids) order by id for update
$$;

-- Take stock for an order; returns the SKU's code, colour, size, MRP and brand rate at this moment.
create or replace function catalog.take_stock(sku uuid, qty int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare k catalog.skus;
begin
  select * into k from catalog.skus where id = sku for update;
  if k.id is null or k.mrp_status <> 'approved' then raise exception 'A size or colour in your cart is not available'; end if;
  if qty <= 0 then raise exception 'Quantity must be above zero'; end if;
  if k.stock < qty then raise exception 'Only % pieces of % are left — reduce the boxes', k.stock, k.code; end if;
  update catalog.skus set stock = stock - qty where id = sku;
  return jsonb_build_object('code', k.code, 'colour', k.colour, 'size', k.size, 'mrp_paise', k.mrp_paise, 'brand_rate_paise', k.brand_rate_paise);
end $$;

create or replace function catalog.return_stock(sku uuid, qty int) returns void
language sql security definer set search_path = '' as $$
  update catalog.skus set stock = stock + qty where id = sku
$$;

-- What one box holds, priced at today's MRP (for the order line).
create or replace function catalog.box_mrp(contents jsonb) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum((c ->> 'qty')::int * k.mrp_paise), 0)::bigint
  from jsonb_array_elements(contents) c join catalog.skus k on k.id = (c ->> 'sku_id')::uuid
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Place the first order (PRD 18.1): between 95% and 105% of the purchase limit at MRP (decision 0010).
-- lines: [{unit_id, boxes, contents: [{sku_id, qty}]}]. Stock is held at once (decision 0010).
create or replace function orders.place_first_order(franchisee uuid, lines jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  fee jsonb; lim bigint; total bigint := 0; ord uuid; sub uuid; line uuid; l jsonb; unit jsonb; brand uuid;
  problem text; c record; boxes int; box_mrp bigint; sub_ids jsonb := '{}'::jsonb; pieces int; taken jsonb; box_contents jsonb;
begin
  if not config.switch_on('orders.b2b_cart') then raise exception 'Ordering is not open yet'; end if;
  if not identity.can_act(franchisee, array['franchisee_owner']) then raise exception 'Only the owner of an approved shop can order'; end if;
  if (select kind from identity.organisations where id = franchisee) <> 'franchisee' then raise exception 'Only franchisees place B2B orders'; end if;
  fee := franchise.fee_state(franchisee);
  lim := (fee ->> 'limit_paise')::bigint;
  if lim <= 0 then raise exception 'Pay the franchisee fee first'; end if;
  if exists (select 1 from orders.b2b_orders o where o.org_id = franchisee and o.status <> 'cancelled') then
    raise exception 'Your first order is already placed';
  end if;
  if jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'The cart is empty'; end if;

  -- Hold stock: lock every SKU in a fixed order so two shops can never take the same last pieces (PRD 23).
  perform catalog.lock_skus(array(select (c2 ->> 'sku_id')::uuid from jsonb_array_elements(lines) x, jsonb_array_elements(x -> 'contents') c2));

  insert into orders.b2b_orders (org_id, kind, total_mrp_paise, limit_paise, placed_by)
    values (franchisee, 'first', 1, lim, auth.uid()) returning id into ord;

  for l in select * from jsonb_array_elements(lines) loop
    unit := catalog.unit_for_order((l ->> 'unit_id')::uuid);
    if unit is null or not (unit ->> 'available')::boolean then raise exception 'A product in your cart is no longer available'; end if;
    brand := (unit ->> 'brand_id')::uuid;
    boxes := (l ->> 'boxes')::int;
    if boxes is null or boxes <= 0 then raise exception '%: number of boxes must be at least 1', unit ->> 'code'; end if;
    problem := catalog.box_problem((unit ->> 'unit_id')::uuid, l -> 'contents');
    if problem is not null then raise exception '% (%): %', unit ->> 'product_name', unit ->> 'code', problem; end if;

    if not sub_ids ? brand::text then
      insert into orders.sub_orders (order_id, org_id, franchisee_id, total_mrp_paise, total_brand_paise, pieces)
        values (ord, brand, franchisee, 0, 0, 0) returning id into sub;
      sub_ids := sub_ids || jsonb_build_object(brand::text, sub);
    end if;
    sub := (sub_ids ->> brand::text)::uuid;
    box_mrp := catalog.box_mrp(l -> 'contents');
    select coalesce(sum((x ->> 'qty')::int), 0) into pieces from jsonb_array_elements(l -> 'contents') x;
    insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, unit_name, product_id, product_name, boxes, pieces_per_box,
                                    contents, box_mrp_paise, line_mrp_paise)
      values (sub, brand, (unit ->> 'unit_id')::uuid, unit ->> 'code', unit ->> 'name', (unit ->> 'product_id')::uuid, unit ->> 'product_name',
              boxes, pieces, '[]'::jsonb, box_mrp, box_mrp * boxes)
      returning id into line;
    box_contents := '[]'::jsonb;
    for c in select (x ->> 'sku_id')::uuid sku, sum((x ->> 'qty')::int) qty from jsonb_array_elements(l -> 'contents') x group by 1 loop
      taken := catalog.take_stock(c.sku, (c.qty * boxes)::int);
      insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise)
        values (line, sub, brand, c.sku, taken ->> 'code', c.qty * boxes, (taken ->> 'mrp_paise')::bigint, (taken ->> 'brand_rate_paise')::bigint);
      box_contents := box_contents || jsonb_build_object('sku_id', c.sku, 'code', taken ->> 'code', 'colour', taken ->> 'colour', 'size', taken ->> 'size', 'qty', c.qty);
    end loop;
    update orders.order_lines set contents = box_contents where id = line;
    total := total + box_mrp * boxes;
  end loop;

  -- 95%–105% of the limit at MRP (decision 0010). Stock on hand and open orders are zero before a first order.
  if total * 100 < lim * 95 then
    raise exception 'Your first order must be at least 95%% of your limit: add goods worth % more at MRP',
      '₹' || to_char(ceil((lim * 95 / 100.0 - total) / 100.0), 'FM99,99,99,990');
  end if;
  if total * 100 > lim * 105 then
    raise exception 'Your first order can be at most 105%% of your limit: remove goods worth % at MRP',
      '₹' || to_char(ceil((total - lim * 105 / 100.0) / 100.0), 'FM99,99,99,990');
  end if;

  update orders.b2b_orders set total_mrp_paise = total where id = ord;
  update orders.sub_orders s set
    total_mrp_paise = (select coalesce(sum(qty * mrp_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    total_brand_paise = (select coalesce(sum(qty * brand_rate_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    pieces = (select coalesce(sum(qty), 0) from orders.line_skus x where x.sub_order_id = s.id)
  where s.order_id = ord;
  perform identity.audit(franchisee, 'order_placed', 'orders.b2b_orders:' || ord, null,
    jsonb_build_object('total_mrp_paise', total, 'limit_paise', lim, 'brands', (select count(*) from orders.sub_orders where order_id = ord)));
  return ord;
end $$;

-- Put a cancelled brand part's stock back.
create or replace function orders.release_stock(sub uuid) returns void
language sql security definer set search_path = '' as $$
  select catalog.return_stock(x.sku_id, x.qty::int)
  from (select sku_id, sum(qty) qty from orders.line_skus where sub_order_id = sub group by sku_id) x
$$;

-- The shop cancels its whole order while no brand has started packing (decision 0010).
create or replace function orders.cancel_my_order(ord uuid, reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare o orders.b2b_orders; s record;
begin
  select * into o from orders.b2b_orders where id = ord for update;
  if o.id is null or not identity.can_act(o.org_id, array['franchisee_owner']) then raise exception 'Order not found'; end if;
  if o.status <> 'placed' then raise exception 'This order is already %', o.status; end if;
  if exists (select 1 from orders.sub_orders where order_id = ord and status <> 'placed') then
    raise exception 'A brand has started packing — ask QAPDA to cancel';
  end if;
  for s in select id from orders.sub_orders where order_id = ord for update loop
    perform orders.release_stock(s.id);
    update orders.sub_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = s.id;
  end loop;
  update orders.b2b_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = ord;
  perform identity.audit(o.org_id, 'order_cancelled', 'orders.b2b_orders:' || ord, null, jsonb_build_object('by', 'shop', 'reason', reason));
end $$;

-- QAPDA staff cancel one brand's part until it is dispatched (decision 0010). Stock goes back to the brand.
create or replace function orders.cancel_sub_order(sub uuid, reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can cancel part of an order'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Give a reason'; end if;
  select * into s from orders.sub_orders where id = sub for update;
  if s.id is null then raise exception 'Not found'; end if;
  if s.status not in ('placed', 'packing') then raise exception 'This part is already %', s.status; end if;
  perform orders.release_stock(sub);
  update orders.sub_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = sub;
  if not exists (select 1 from orders.sub_orders where order_id = s.order_id and status <> 'cancelled') then
    update orders.b2b_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = s.order_id;
  end if;
  perform identity.audit(s.org_id, 'sub_order_cancelled', 'orders.sub_orders:' || sub, jsonb_build_object('status', s.status),
    jsonb_build_object('by', 'qapda', 'reason', reason));
end $$;

-- The brand starts packing (packing station with box QR comes next).
create or replace function orders.start_packing(sub uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders;
begin
  select * into s from orders.sub_orders where id = sub for update;
  if s.id is null or not identity.can_act(s.org_id, array['brand_owner', 'packing']) then raise exception 'Not found'; end if;
  if s.status <> 'placed' then raise exception 'This order is already %', s.status; end if;
  update orders.sub_orders set status = 'packing', packing_started_at = now() where id = sub;
  perform identity.audit(s.org_id, 'packing_started', 'orders.sub_orders:' || sub, null, null);
end $$;

-- Where the brand ships to: the franchisee's name and address, only for the brand's own sub-orders.
create or replace function orders.ship_to(sub uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('name', o.name, 'address', (select k.details ->> 'address' from identity.kyc_applications k
          where k.org_id = o.id order by k.submitted_at desc limit 1))
  from orders.sub_orders s join identity.organisations o on o.id = s.franchisee_id
  where s.id = sub and (s.org_id = any (identity.my_org_ids()) or identity.is_qapda_staff())
$$;

revoke execute on all functions in schema orders from public;
revoke execute on function inventory.stock_on_hand_mrp(uuid), catalog.live_brands(), catalog.box_problem(uuid, jsonb), catalog.unit_for_order(uuid),
  catalog.lock_skus(uuid[]), catalog.take_stock(uuid, int), catalog.return_stock(uuid, int), catalog.box_mrp(jsonb) from public;
-- Apps may check a box and list brands; holding and returning stock happen only inside order functions.
grant execute on function catalog.box_problem(uuid, jsonb), orders.place_first_order(uuid, jsonb), orders.cancel_my_order(uuid, text),
  orders.cancel_sub_order(uuid, text), orders.start_packing(uuid), orders.ship_to(uuid), catalog.live_brands() to authenticated;
grant execute on all functions in schema orders to service_role;
grant execute on function inventory.stock_on_hand_mrp(uuid), catalog.live_brands(), catalog.box_problem(uuid, jsonb), catalog.unit_for_order(uuid),
  catalog.lock_skus(uuid[]), catalog.take_stock(uuid, int), catalog.return_stock(uuid, int), catalog.box_mrp(jsonb) to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('orders.b2b_cart', null, false, 'Store OS: catalogue, cart and first order; Brand Panel and Admin: orders');
