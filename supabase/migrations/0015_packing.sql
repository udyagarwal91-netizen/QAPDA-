-- 0015 Stickers, packing station and dispatch (PRD 16.1, 16.2, 16.6, 16.7; specs/orders, specs/brand-panel). Additive.
-- Inventory owns pieces, boxes and scans; orders owns which box belongs to which order line. Each module changes its own
-- tables and calls the other's functions (CLAUDE.md rule 1). No money moves.

-- ---------------------------------------------------------------------------------------------------------
-- Serial check character (Luhn mod 32), same as core/inventory-qr serial.ts.
create or replace function inventory.serial_valid(s text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare a constant text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; f int := 2; total int := 0; v int; add int; i int;
begin
  if s is null or s !~ '^[2-9A-HJ-NP-Z]{10}$' then return false; end if;
  for i in reverse 9..1 loop
    v := strpos(a, substr(s, i, 1)) - 1;
    add := f * v;
    f := case when f = 2 then 1 else 2 end;
    total := total + add / 32 + add % 32;
  end loop;
  return substr(a, (32 - total % 32) % 32 + 1, 1) = substr(s, 10, 1);
end $$;

-- What inventory needs to know about a SKU (catalog owns SKUs).
create or replace function catalog.sku_brief(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'org_id', s.org_id, 'code', s.code, 'mrp_status', s.mrp_status) from catalog.skus s where s.id = sku
$$;
revoke execute on function catalog.sku_brief(uuid) from public;
grant execute on function catalog.sku_brief(uuid) to service_role;

-- Stickers: serials made on the brand's device are registered as printed pieces of one SKU (PRD 16.1).
-- The serial carries nothing but itself; the piece row maps it to SKU, brand, MRP and print date.
create or replace function inventory.issue_pieces(sku uuid, serials text[]) returns int
language plpgsql security definer set search_path = '' as $$
declare k jsonb := catalog.sku_brief(sku); org uuid; bad text; n int;
begin
  if not config.switch_on('inventory.qr_stickers') then raise exception 'Stickers are not open yet'; end if;
  org := (k ->> 'org_id')::uuid;
  if k is null or not identity.can_act(org, array['brand_owner', 'packing']) then raise exception 'SKU not found'; end if;
  if k ->> 'mrp_status' <> 'approved' then raise exception 'The MRP of % is not approved yet — stickers print the MRP', k ->> 'code'; end if;
  n := coalesce(array_length(serials, 1), 0);
  if n < 1 or n > 2000 then raise exception 'Print between 1 and 2,000 stickers at a time'; end if;
  select x into bad from unnest(serials) x where not inventory.serial_valid(x) limit 1;
  if bad is not null then raise exception 'Not a valid QAPDA serial: %', bad; end if;
  if (select count(distinct x) from unnest(serials) x) <> n then raise exception 'A serial is repeated'; end if;
  insert into inventory.pieces (serial, org_id, sku_id, status) select x, org, sku, 'printed' from unnest(serials) x;
  perform identity.audit(org, 'stickers_issued', 'catalog.skus:' || sku, null, jsonb_build_object('count', n, 'sku', k ->> 'code'));
  return n;
exception when unique_violation then
  raise exception 'A serial was already used — print again (new serials are made each time)';
end $$;

-- A damaged sticker: the serial is voided for good (PRD 16.1, 16.7). Only an unpacked printed piece.
create or replace function inventory.void_piece(piece text, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare p inventory.pieces;
begin
  select * into p from inventory.pieces where serial = upper(piece) for update;
  if p.serial is null or not identity.can_act(p.org_id, array['brand_owner', 'packing']) then raise exception 'Piece not found'; end if;
  if p.status <> 'printed' then raise exception 'Only a printed piece that is not in a box can be voided (it is %)', p.status; end if;
  update inventory.pieces set status = 'void' where serial = p.serial;
  insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    values (p.serial, p.org_id, auth.uid(), 'reprint', 'accepted', coalesce(reason, 'voided'), 'brand-panel', now());
end $$;

-- Pack one box: the scanned pieces must be the brand's printed pieces and match `expected` ({sku_id: qty}) exactly
-- (PRD 16.2: no short, over, wrong or duplicate). Creates the sealed box, links the pieces, logs the scans.
-- Called by orders.seal_box only.
create or replace function inventory.pack_box(brand uuid, box text, serials text[], expected jsonb, addressed_to uuid,
                                              order_ref uuid, box_no int, box_count int) returns void
language plpgsql security definer set search_path = '' as $$
declare got jsonb; bad text; n int := coalesce(array_length(serials, 1), 0);
begin
  if not inventory.serial_valid(box) then raise exception 'The box label serial is not valid'; end if;
  if exists (select 1 from inventory.boxes where serial = box) or exists (select 1 from inventory.pieces where serial = box) then
    raise exception 'That box serial is already used';
  end if;
  if (select count(distinct x) from unnest(serials) x) <> n then raise exception 'A piece was scanned twice'; end if;
  perform 1 from inventory.pieces where serial = any (serials) order by serial for update;
  select x into bad from unnest(serials) x
    where not exists (select 1 from inventory.pieces p where p.serial = x and p.org_id = brand) limit 1;
  if bad is not null then raise exception 'Piece % is not one of your stickers', bad; end if;
  select x into bad from unnest(serials) x join inventory.pieces p on p.serial = x where p.status <> 'printed' limit 1;
  if bad is not null then raise exception 'Piece % is already packed, dispatched or void', bad; end if;
  select coalesce(jsonb_object_agg(sku_id, c), '{}') into got
    from (select p.sku_id::text sku_id, count(*) c from inventory.pieces p where p.serial = any (serials) group by p.sku_id) t;
  if got <> (select coalesce(jsonb_object_agg(key, value::int), '{}') from jsonb_each_text(expected)) then
    raise exception 'The box does not match the order line (short, over or a wrong size or colour)';
  end if;
  insert into inventory.boxes (serial, org_id, kind, order_id, box_no, box_count, status, addressed_to)
    values (box, brand, 'dispatch', order_ref, box_no, box_count, 'sealed', addressed_to);
  update inventory.pieces set status = 'packed', box_serial = box where serial = any (serials);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at)
    select x, box, brand, auth.uid(), 'pack', 'accepted', 'packing-station', now() from unnest(serials) x;
  insert into inventory.scan_events (box_serial, org_id, user_id, action, result, device_id, scanned_at)
    values (box, brand, auth.uid(), 'seal', 'accepted', 'packing-station', now());
end $$;

-- Undo packing (an order part cancelled before dispatch): boxes emptied, pieces back to printed.
create or replace function inventory.unpack_boxes(box_serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update inventory.pieces set status = 'printed', box_serial = null where box_serial = any (box_serials) and status = 'packed';
  update inventory.boxes set status = 'emptied' where serial = any (box_serials) and status = 'sealed';
end $$;

-- Dispatch boxes: boxes and their pieces are on the way (PRD 16.6).
create or replace function inventory.dispatch_boxes(box_serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from inventory.boxes b where b.serial = any (box_serials) and b.status <> 'sealed') then raise exception 'Every box must be sealed'; end if;
  update inventory.boxes set status = 'dispatched' where serial = any (box_serials);
  update inventory.pieces set status = 'dispatched' where box_serial = any (box_serials);
  insert into inventory.scan_events (box_serial, org_id, user_id, action, result, device_id, scanned_at)
    select b.serial, b.org_id, auth.uid(), 'dispatch', 'accepted', 'brand-panel', now() from inventory.boxes b where b.serial = any (box_serials);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Which sealed box belongs to which order line (orders module).
create table orders.packed_boxes (
  box_serial    char(10) primary key,
  sub_order_id  uuid not null references orders.sub_orders(id),
  line_id       uuid not null references orders.order_lines(id),
  org_id        uuid not null references identity.organisations(id),  -- the brand
  box_no        integer not null,
  pieces        text[] not null,
  packed_by     uuid not null,
  packed_at     timestamptz not null default now(),
  unpacked_at   timestamptz
);
create index packed_boxes_sub on orders.packed_boxes (sub_order_id);
alter table orders.packed_boxes enable row level security;
create policy packed_boxes_visible on orders.packed_boxes for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids())
         or exists (select 1 from orders.sub_orders s where s.id = packed_boxes.sub_order_id and s.franchisee_id = any (identity.my_org_ids())));
grant select on orders.packed_boxes to authenticated;
grant all on orders.packed_boxes to service_role;

-- Seal one box of an order line at the packing station. Returns the box number within the brand's part.
create or replace function orders.seal_box(sub uuid, line uuid, box text, serials text[]) returns int
language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders; l orders.order_lines; expected jsonb; no int; total int; b text := upper(box); ps text[];
begin
  if not config.switch_on('inventory.box_labels') then raise exception 'The packing station is not open yet'; end if;
  select * into s from orders.sub_orders where id = sub for update;
  if s.id is null or not identity.can_act(s.org_id, array['brand_owner', 'packing']) then raise exception 'Order not found'; end if;
  if s.status <> 'packing' then raise exception 'Start packing first (this part is %)', s.status; end if;
  select * into l from orders.order_lines where id = line and sub_order_id = sub;
  if l.id is null then raise exception 'Order line not found'; end if;
  if (select count(*) from orders.packed_boxes where line_id = line and unpacked_at is null) >= l.boxes then
    raise exception 'All % boxes of this line are already packed', l.boxes;
  end if;
  ps := array(select upper(x) from unnest(serials) x);
  select jsonb_object_agg(sku_id, q) into expected from
    (select (c ->> 'sku_id') sku_id, sum((c ->> 'qty')::int) q from jsonb_array_elements(l.contents) c group by 1) t;
  select coalesce(sum(boxes), 0) into total from orders.order_lines where sub_order_id = sub;
  select count(*) + 1 into no from orders.packed_boxes where sub_order_id = sub and unpacked_at is null;
  perform inventory.pack_box(s.org_id, b, ps, expected, s.franchisee_id, sub, no, total);
  insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by)
    values (b, sub, line, s.org_id, no, ps, auth.uid());
  perform identity.audit(s.org_id, 'box_sealed', 'orders.sub_orders:' || sub, null, jsonb_build_object('box', b, 'box_no', no, 'pieces', array_length(ps, 1)));
  return no;
end $$;

-- Dispatch the brand's part once every box is sealed (forward freight is QAPDA's cost).
create or replace function orders.dispatch_sub_order(sub uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders; missing int;
begin
  select * into s from orders.sub_orders where id = sub for update;
  if s.id is null or not identity.can_act(s.org_id, array['brand_owner', 'packing']) then raise exception 'Order not found'; end if;
  if s.status <> 'packing' then raise exception 'This part is %', s.status; end if;
  select coalesce(sum(l.boxes), 0) - (select count(*) from orders.packed_boxes p where p.sub_order_id = sub and p.unpacked_at is null)
    into missing from orders.order_lines l where l.sub_order_id = sub;
  if missing > 0 then raise exception '% box(es) still to pack', missing; end if;
  perform inventory.dispatch_boxes(array(select box_serial::text from orders.packed_boxes where sub_order_id = sub and unpacked_at is null));
  update orders.sub_orders set status = 'dispatched' where id = sub;
  perform identity.audit(s.org_id, 'dispatched', 'orders.sub_orders:' || sub, null, null);
end $$;

-- Replaces 0014: cancelling a part that was being packed also unpacks its boxes (pieces back to printed).
create or replace function orders.cancel_sub_order(sub uuid, reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can cancel part of an order'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Give a reason'; end if;
  select * into s from orders.sub_orders where id = sub for update;
  if s.id is null then raise exception 'Not found'; end if;
  if s.status not in ('placed', 'packing') then raise exception 'This part is already %', s.status; end if;
  perform inventory.unpack_boxes(array(select box_serial::text from orders.packed_boxes where sub_order_id = sub and unpacked_at is null));
  update orders.packed_boxes set unpacked_at = now() where sub_order_id = sub and unpacked_at is null;
  perform orders.release_stock(sub);
  update orders.sub_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = sub;
  if not exists (select 1 from orders.sub_orders where order_id = s.order_id and status <> 'cancelled') then
    update orders.b2b_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = s.order_id;
  end if;
  perform identity.audit(s.org_id, 'sub_order_cancelled', 'orders.sub_orders:' || sub, jsonb_build_object('status', s.status),
    jsonb_build_object('by', 'qapda', 'reason', reason));
end $$;

revoke execute on function inventory.serial_valid(text), inventory.issue_pieces(uuid, text[]), inventory.void_piece(text, text),
  inventory.pack_box(uuid, text, text[], jsonb, uuid, uuid, int, int), inventory.unpack_boxes(text[]), inventory.dispatch_boxes(text[]),
  orders.seal_box(uuid, uuid, text, text[]), orders.dispatch_sub_order(uuid), orders.cancel_sub_order(uuid, text) from public;
grant execute on function inventory.serial_valid(text), inventory.issue_pieces(uuid, text[]), inventory.void_piece(text, text),
  orders.seal_box(uuid, uuid, text, text[]), orders.dispatch_sub_order(uuid), orders.cancel_sub_order(uuid, text) to authenticated;
grant execute on all functions in schema inventory, orders to service_role;
