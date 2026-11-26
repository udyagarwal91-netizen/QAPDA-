-- 0018 Own products in the shop (PRD 19.2, 19.4, 20.2). Additive. Posts no money of its own: an own product sold in the
-- shop settles nothing (cash) or is paid to the shop like any POS UPI / card bill (migration 0017).
-- The shop adds unlimited own products, sets its own price, keeps a stock count, prints labels (a QAPDA code) or uses
-- the barcode already on the goods, and sells them on the same bill as brand pieces. Online listing comes later.

-- ---------------------------------------------------------------------------------------------------------
-- Catalog: an own item is one sellable variant (name · colour · size) of an own product (catalog.products, ownership 'own').
create table catalog.own_items (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references identity.organisations(id),      -- the shop
  product_id   uuid not null references catalog.products(id),
  code         text not null check (code ~ '^[A-Z0-9-]{4,32}$'),         -- QAPDA label code or the goods' own barcode
  colour       text,
  size         text,
  price_paise  bigint not null check (price_paise > 0),                   -- the shop's price, GST included
  mrp_paise    bigint check (mrp_paise > 0),                              -- printed MRP, if any (price may not exceed it)
  stock        integer not null default 0 check (stock >= 0),
  active       boolean not null default true,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (org_id, code),
  check (mrp_paise is null or price_paise <= mrp_paise)
);
create table catalog.own_stock_moves (
  id         bigint generated always as identity primary key,
  item_id    uuid not null references catalog.own_items(id),
  org_id     uuid not null references identity.organisations(id),
  change     integer not null check (change <> 0),
  reason     text not null,          -- 'added', 'correction', 'sold', 'returned'
  ref        text,                   -- e.g. the POS bill
  by_user    uuid,
  at         timestamptz not null default now()
);
create index own_moves_item on catalog.own_stock_moves (item_id, at desc);
alter table catalog.own_items enable row level security;
alter table catalog.own_stock_moves enable row level security;
create policy own_items_visible on catalog.own_items for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy own_moves_visible on catalog.own_stock_moves for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on catalog.own_items, catalog.own_stock_moves to authenticated;
grant all on catalog.own_items, catalog.own_stock_moves to service_role;

-- A new label code: "S" + 7 characters from the serial alphabet (never 10 characters, so never mistaken for a piece).
create or replace function catalog.new_own_code() returns text
language sql volatile set search_path = '' as $$
  select 'S' || string_agg(substr('23456789ABCDEFGHJKLMNPQRSTUVWXYZ', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 7)
$$;

-- Add or change an own item. Returns the item id. Owner only (prices are his decision); the cashier can sell and count.
create or replace function catalog.save_own_item(shop uuid, item_id uuid, details jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items; prod uuid; nm text := trim(coalesce(details ->> 'name', '')); hsn text := trim(coalesce(details ->> 'hsn', ''));
        gst int; price bigint; mrp bigint; new_code text := upper(regexp_replace(coalesce(details ->> 'code', ''), '\s', '', 'g')); new_id uuid;
begin
  if not config.switch_on('pos.own_products') then raise exception 'Own products are not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner can add or change products'; end if;
  if (select kind from identity.organisations where id = shop) <> 'franchisee' then raise exception 'Only shops have own products'; end if;
  if length(nm) < 2 or length(nm) > 80 then raise exception 'Give the product a name (2–80 letters)'; end if;
  if hsn !~ '^[0-9]{4,8}$' then raise exception 'HSN code is 4 to 8 digits (on your purchase bill)'; end if;
  gst := (details ->> 'gst_bps')::int;
  if gst is null or gst not in (0, 500, 1200, 1800, 2800) then raise exception 'Choose GST: 0%%, 5%%, 12%%, 18%% or 28%%'; end if;
  price := (details ->> 'price_paise')::bigint;
  if price is null or price <= 0 or price > 100000000 then raise exception 'Enter your selling price'; end if;
  mrp := nullif(details ->> 'mrp_paise', '')::bigint;
  if mrp is not null and price > mrp then raise exception 'Selling price cannot be more than the MRP'; end if;
  if new_code = '' then new_code := catalog.new_own_code(); end if;
  if new_code !~ '^[A-Z0-9-]{4,32}$' then raise exception 'Barcode can have letters, digits and dashes (4–32)'; end if;
  if exists (select 1 from catalog.own_items where org_id = shop and code = new_code and id is distinct from item_id) then
    raise exception 'Another of your products already has this code';
  end if;
  if item_id is null then
    insert into catalog.products (org_id, ownership, base_code, name, hsn, gst_bps, returnable, status)
      values (shop, 'own', 'OWN-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12)), nm, hsn, gst, false, 'live') returning id into prod;
    insert into catalog.own_items (org_id, product_id, code, colour, size, price_paise, mrp_paise)
      values (shop, prod, new_code, nullif(trim(details ->> 'colour'), ''), nullif(trim(details ->> 'size'), ''), price, mrp) returning id into new_id;
    perform identity.audit(shop, 'own_item_added', 'catalog.own_items:' || new_id, null, details || jsonb_build_object('code', new_code));
    if coalesce((details ->> 'stock')::int, 0) > 0 then perform catalog.move_own_stock(new_id, (details ->> 'stock')::int, 'added', null); end if;
    return new_id;
  end if;
  select * into it from catalog.own_items where id = item_id and org_id = shop for update;
  if it.id is null then raise exception 'Product not found'; end if;
  update catalog.products set name = nm, hsn = save_own_item.hsn, gst_bps = gst where id = it.product_id;
  update catalog.own_items set code = new_code, colour = nullif(trim(details ->> 'colour'), ''), size = nullif(trim(details ->> 'size'), ''),
    price_paise = price, mrp_paise = mrp, active = coalesce((details ->> 'active')::boolean, true), updated_at = now() where id = item_id;
  perform identity.audit(shop, 'own_item_changed', 'catalog.own_items:' || item_id,
    jsonb_build_object('price_paise', it.price_paise, 'code', it.code), details || jsonb_build_object('code', new_code));
  return item_id;
end $$;

-- Stock moves (internal): never below zero; every move logged.
create or replace function catalog.move_own_stock(item uuid, change int, reason text, ref text) returns int
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items;
begin
  select * into it from catalog.own_items where id = item for update;
  if it.id is null then raise exception 'Product not found'; end if;
  if it.stock + change < 0 then raise exception '% has only % in stock', (select name from catalog.products where id = it.product_id), it.stock; end if;
  update catalog.own_items set stock = stock + change, updated_at = now() where id = item;
  insert into catalog.own_stock_moves (item_id, org_id, change, reason, ref, by_user) values (item, it.org_id, change, reason, ref, auth.uid());
  return it.stock + change;
end $$;

-- The shop counts in new stock or corrects the count (owner or cashier).
create or replace function catalog.adjust_own_stock(shop uuid, item uuid, change int, reason text) returns int
language plpgsql security definer set search_path = '' as $$
begin
  if not config.switch_on('pos.own_products') then raise exception 'Own products are not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can change stock'; end if;
  if not exists (select 1 from catalog.own_items where id = item and org_id = shop) then raise exception 'Product not found'; end if;
  if change is null or change = 0 or abs(change) > 100000 then raise exception 'Enter how many pieces to add or remove'; end if;
  return catalog.move_own_stock(item, change, case when change > 0 then 'added' else 'correction' end || coalesce(': ' || nullif(trim(reason), ''), ''), null);
end $$;

-- What the counter needs for an own item scanned by code.
create or replace function catalog.own_item_for_sale(shop uuid, scanned text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('ok', true, 'kind', 'own', 'id', i.id, 'code', i.code, 'label', concat_ws(' · ', p.name, i.colour, i.size),
                            'hsn', p.hsn, 'gst_bps', p.gst_bps, 'price_paise', i.price_paise, 'stock', i.stock)
    from catalog.own_items i join catalog.products p on p.id = i.product_id
   where i.org_id = shop and i.code = scanned and i.active
$$;

-- ---------------------------------------------------------------------------------------------------------
-- POS: bill lines can be own items (quantity) as well as brand pieces.
alter table pos.sale_lines alter column piece_serial drop not null;
alter table pos.sale_lines alter column sku_id drop not null;
alter table pos.sale_lines alter column brand_id drop not null;
alter table pos.sale_lines add column own_item_id uuid;
alter table pos.sale_lines add column qty integer not null default 1 check (qty > 0);
alter table pos.sale_lines add constraint sale_line_kind check ((piece_serial is not null and own_item_id is null and qty = 1)
                                                               or (piece_serial is null and own_item_id is not null));

-- Replaces 0017: a scanned code is a brand piece (10-character serial) or one of the shop's own items.
create or replace function pos.ring_up(shop uuid, piece text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s text := upper(regexp_replace(coalesce(piece, ''), '[\s]', '', 'g')); p text := replace(s, '-', ''); r jsonb; own jsonb;
begin
  if not config.switch_on('pos.sales') then raise exception 'The POS is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can sell'; end if;
  if length(p) = 10 then
    r := inventory.piece_for_sale(shop, p);
    if (r ->> 'ok')::boolean or r ->> 'reason' <> 'This code is not a QAPDA piece' then
      if not (r ->> 'ok')::boolean then return r; end if;
      if exists (select 1 from pos.sale_lines l join pos.sales x on x.id = l.sale_id where l.piece_serial = p and x.status = 'awaiting_payment') then
        return jsonb_build_object('ok', false, 'reason', 'This piece is in a bill waiting for payment');
      end if;
      return jsonb_build_object('ok', true, 'kind', 'piece', 'serial', p) || (catalog.sku_sale_info((r ->> 'sku_id')::uuid) - 'brand_id' - 'mrp_paise');
    end if;
  end if;
  if config.switch_on('pos.own_products') then
    own := catalog.own_item_for_sale(shop, s);
    if own is not null then
      if (own ->> 'stock')::int <= 0 then return jsonb_build_object('ok', false, 'reason', (own ->> 'label') || ' is out of stock — add stock first'); end if;
      return own || jsonb_build_object('serial', own ->> 'code');
    end if;
  end if;
  return jsonb_build_object('ok', false, 'reason', 'This code is not a QAPDA piece or one of your products');
end $$;

-- Replaces 0017: brand pieces once each; an own item scanned n times is one line of n.
create or replace function pos.create_sale(shop uuid, pieces text[], pay_method text, customer_phone text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare codes text[] := array(select upper(regexp_replace(x, '\s', '', 'g')) from unnest(coalesce(pieces, '{}')) x);
        sale uuid := gen_random_uuid(); cust uuid; c record; r jsonb; info jsonb; g jsonb; tot bigint := 0; tax bigint := 0; seller jsonb; pay jsonb;
        ph text := nullif(regexp_replace(coalesce(customer_phone, ''), '\D', '', 'g'), ''); line_total bigint;
begin
  if not config.switch_on('pos.sales') then raise exception 'The POS is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can sell'; end if;
  if coalesce(array_length(codes, 1), 0) = 0 then raise exception 'Scan at least one piece'; end if;
  if array_length(codes, 1) > 500 then raise exception 'At most 500 items in one bill'; end if;
  if pay_method not in ('cash', 'upi', 'card') then raise exception 'Choose cash, UPI or card'; end if;
  if ph is not null then
    if length(ph) = 10 then ph := '91' || ph; end if;
    if ph !~ '^91[6-9][0-9]{9}$' then raise exception 'Customer mobile must be a 10-digit Indian mobile number'; end if;
    insert into pos.customers (org_id, phone) values (shop, ph)
      on conflict (org_id, phone) do update set last_at = now(), visits = pos.customers.visits + 1 returning id into cust;
  end if;
  select jsonb_build_object('name', coalesce(k.details ->> 'legal_name', o.name), 'trade_name', o.name, 'gstin', k.details ->> 'gstin',
                            'address', k.details ->> 'address', 'state_code', left(k.details ->> 'gstin', 2))
    into seller from identity.organisations o
    left join lateral (select details from identity.kyc_applications where org_id = o.id and status = 'approved' order by decided_at desc limit 1) k on true
   where o.id = shop;
  if seller ->> 'gstin' is null then raise exception 'Your GST number is missing — contact QAPDA'; end if;
  insert into pos.sales (id, org_id, customer_id, method, status, total_paise, taxable_paise, tax_paise, seller, created_by)
    values (sale, shop, cust, pay_method, 'awaiting_payment', 1, 0, 0, seller, auth.uid());
  for c in select x code, count(*)::int n, min(o) first_at from unnest(codes) with ordinality t(x, o) group by x order by min(o) loop
    r := pos.ring_up(shop, c.code);
    if not (r ->> 'ok')::boolean then raise exception '%: %', c.code, r ->> 'reason'; end if;
    if r ->> 'kind' = 'piece' then
      if c.n > 1 then raise exception 'A piece was scanned twice'; end if;
      info := catalog.sku_sale_info((r ->> 'id')::uuid);
      g := pos.gst_split((info ->> 'price_paise')::bigint, (info ->> 'gst_bps')::int);
      insert into pos.sale_lines (sale_id, org_id, piece_serial, sku_id, brand_id, label, hsn, gst_bps, price_paise, taxable_paise, cgst_paise, sgst_paise)
        values (sale, shop, r ->> 'serial', (info ->> 'id')::uuid, (info ->> 'brand_id')::uuid, info ->> 'label', info ->> 'hsn', (info ->> 'gst_bps')::int,
                (info ->> 'price_paise')::bigint, (g ->> 'taxable')::bigint, (g ->> 'cgst')::bigint, (g ->> 'sgst')::bigint);
      line_total := (info ->> 'price_paise')::bigint;
    else
      if c.n > (r ->> 'stock')::int then raise exception '% has only % in stock', r ->> 'label', r ->> 'stock'; end if;
      line_total := (r ->> 'price_paise')::bigint * c.n;
      g := pos.gst_split(line_total, (r ->> 'gst_bps')::int);
      insert into pos.sale_lines (sale_id, org_id, own_item_id, qty, label, hsn, gst_bps, price_paise, taxable_paise, cgst_paise, sgst_paise)
        values (sale, shop, (r ->> 'id')::uuid, c.n, r ->> 'label', r ->> 'hsn', (r ->> 'gst_bps')::int,
                line_total, (g ->> 'taxable')::bigint, (g ->> 'cgst')::bigint, (g ->> 'sgst')::bigint);
    end if;
    tot := tot + line_total;
    tax := tax + (g ->> 'cgst')::bigint + (g ->> 'sgst')::bigint;
  end loop;
  update pos.sales set total_paise = tot, tax_paise = tax, taxable_paise = tot - tax where id = sale;
  if pay_method = 'cash' then
    perform pos.complete_sale(sale);
    return jsonb_build_object('sale', sale, 'status', 'completed', 'total_paise', tot);
  end if;
  pay := payments.start(shop, 'pos_sale', sale, tot, pay_method);
  update pos.sales set payment_id = (pay ->> 'id')::uuid where id = sale;
  return jsonb_build_object('sale', sale, 'status', 'awaiting_payment', 'total_paise', tot, 'payment', pay);
end $$;

-- Replaces 0017: completing also takes own items out of stock.
create or replace function pos.complete_sale(sale uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s pos.sales; l record;
begin
  select * into s from pos.sales where id = sale for update;
  if s.status <> 'awaiting_payment' then raise exception 'This bill is %', s.status; end if;
  if exists (select 1 from pos.sale_lines where sale_id = sale and piece_serial is not null) then
    perform inventory.mark_sold(s.org_id, array(select piece_serial from pos.sale_lines where sale_id = sale and piece_serial is not null));
  end if;
  for l in select own_item_id, qty from pos.sale_lines where sale_id = sale and own_item_id is not null loop
    perform catalog.move_own_stock(l.own_item_id, -l.qty, 'sold', 'pos.sales:' || sale);
  end loop;
  update pos.sales set status = 'completed', completed_at = now(), invoice_no = pos.next_number(s.org_id, 'INV') where id = sale;
  perform identity.audit(s.org_id, 'pos_sale', 'pos.sales:' || sale, null, jsonb_build_object('total_paise', s.total_paise, 'method', s.method));
end $$;

-- Return whole bill lines (a brand piece, or all of an own item's quantity). Credit note; stock back; cash refund.
create or replace function pos.return_lines(sale uuid, line_ids uuid[], reason text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s pos.sales; amt bigint; rid uuid := gen_random_uuid(); cn text; n int := coalesce(array_length(line_ids, 1), 0); l record; ps text[];
begin
  select * into s from pos.sales where id = sale for update;
  if s.id is null or not identity.can_act(s.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Bill not found'; end if;
  if s.status <> 'completed' then raise exception 'Only a completed bill can have returns'; end if;
  if n = 0 then raise exception 'Choose what is coming back'; end if;
  if (select count(*) from pos.sale_lines where sale_id = sale and id = any (line_ids) and return_id is null) <> n then
    raise exception 'A line is not on this bill or was already returned';
  end if;
  select sum(price_paise) into amt from pos.sale_lines where sale_id = sale and id = any (line_ids);
  ps := array(select piece_serial from pos.sale_lines where sale_id = sale and id = any (line_ids) and piece_serial is not null);
  if coalesce(array_length(ps, 1), 0) > 0 then perform inventory.unsell(s.org_id, ps); end if;
  for l in select own_item_id, qty from pos.sale_lines where sale_id = sale and id = any (line_ids) and own_item_id is not null loop
    perform catalog.move_own_stock(l.own_item_id, l.qty, 'returned', 'pos.sales:' || sale);
  end loop;
  cn := pos.next_number(s.org_id, 'CN');
  insert into pos.returns (id, sale_id, org_id, credit_note_no, amount_paise, reason, created_by)
    values (rid, sale, s.org_id, cn, amt, nullif(trim(reason), ''), auth.uid());
  update pos.sale_lines set return_id = rid where sale_id = sale and id = any (line_ids);
  perform identity.audit(s.org_id, 'pos_return', 'pos.sales:' || sale, null, jsonb_build_object('credit_note', cn, 'amount_paise', amt, 'lines', n));
  return jsonb_build_object('return', rid, 'credit_note_no', cn, 'amount_paise', amt);
end $$;

revoke execute on function catalog.new_own_code(), catalog.save_own_item(uuid, uuid, jsonb), catalog.move_own_stock(uuid, int, text, text),
  catalog.adjust_own_stock(uuid, uuid, int, text), catalog.own_item_for_sale(uuid, text), pos.return_lines(uuid, uuid[], text) from public;
grant execute on function catalog.save_own_item(uuid, uuid, jsonb), catalog.adjust_own_stock(uuid, uuid, int, text), pos.return_lines(uuid, uuid[], text) to authenticated;
grant execute on all functions in schema catalog, pos to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('pos.own_products', null, false, 'Store OS: the shop''s own products — add, price, stock, labels, sell at the POS');
