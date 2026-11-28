-- 0016 Receive by box (PRD 16.3, 16.7). Additive. Posts no money.
-- The shop scans a box label: if the box is on its order and on the way, one tap receives every piece in it (the piece
-- is now the shop's stock and its 30-day return clock starts). Pieces the shop says are missing are not received and
-- are raised to QAPDA and the brand. A box scanned at the wrong shop is refused and raised. A shop can also say the
-- remaining boxes of an order never came. Problems are decided later by QAPDA (Admin "Orders & discrepancies").

-- ---------------------------------------------------------------------------------------------------------
-- Inventory side (called only by the orders functions below).

-- How a SKU is shown to a shop receiving it (catalog owns SKUs).
create or replace function catalog.sku_label(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'code', s.code, 'product', p.name, 'colour', s.colour, 'size', s.size, 'mrp_paise', s.mrp_paise)
    from catalog.skus s join catalog.products p on p.id = s.product_id where s.id = sku
$$;
revoke execute on function catalog.sku_label(uuid) from public;
grant execute on function catalog.sku_label(uuid) to service_role;

-- What is in a box, for the shop that is about to receive it.
create or replace function inventory.box_contents(box text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('serial', p.serial, 'status', p.status, 'sku', catalog.sku_label(p.sku_id))
                            order by p.sku_id, p.serial), '[]'::jsonb)
    from inventory.pieces p where p.box_serial = box;
$$;

-- Receive a dispatched box at `shop`: every dispatched piece not reported missing is received now.
-- Returns {received: [...], missing: [...], skipped: [{serial, status}]}.
create or replace function inventory.receive_box(box text, shop uuid, missing text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare b inventory.boxes; got text[]; skipped jsonb; bad text;
begin
  select * into b from inventory.boxes where serial = box for update;
  if b.serial is null or b.kind <> 'dispatch' then raise exception 'Box not found'; end if;
  if b.status <> 'dispatched' then raise exception 'Box is %', b.status; end if;
  if b.addressed_to is distinct from shop then raise exception 'Box is addressed to another shop'; end if;
  select x into bad from unnest(missing) x where not exists (select 1 from inventory.pieces p where p.serial = x and p.box_serial = box) limit 1;
  if bad is not null then raise exception 'Piece % is not in this box', bad; end if;
  perform 1 from inventory.pieces where box_serial = box order by serial for update;
  select coalesce(jsonb_agg(jsonb_build_object('serial', serial, 'status', status)), '[]') into skipped
    from inventory.pieces where box_serial = box and status <> 'dispatched' and not (serial = any (missing));
  with r as (
    update inventory.pieces set status = 'received', holder_org_id = shop, received_at = now()
     where box_serial = box and status = 'dispatched' and not (serial = any (missing))
    returning serial)
  select coalesce(array_agg(serial::text order by serial), '{}') into got from r;
  update inventory.boxes set status = 'received' where serial = box;
  insert into inventory.scan_events (box_serial, org_id, user_id, action, result, device_id, scanned_at)
    values (box, shop, auth.uid(), 'receive', 'accepted', 'store-os', now());
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    select x, box, shop, auth.uid(), 'receive', 'rejected', 'reported missing by the shop', 'store-os', now() from unnest(missing) x;
  return jsonb_build_object('received', to_jsonb(got), 'missing', to_jsonb(missing), 'skipped', skipped);
end $$;

-- Box status for the orders module (it never reads inventory tables directly).
create or replace function inventory.box_status(box text) returns text
language sql stable security definer set search_path = '' as $$ select status from inventory.boxes where serial = box $$;
create or replace function inventory.box_received(box text) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select status in ('received', 'opened', 'emptied') from inventory.boxes where serial = box and kind = 'dispatch'), false)
$$;

-- Log a box scan that was refused (kept even though nothing else changes).
create or replace function inventory.log_box_refused(box text, shop uuid, reason text) returns void
language sql security definer set search_path = '' as $$
  insert into inventory.scan_events (box_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
  values (box, shop, auth.uid(), 'receive', 'rejected', reason, 'store-os', now());
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Orders side: problems raised at receiving, for QAPDA to decide (PRD 16.3, 16.7, 20 — within 7 days).
create table orders.discrepancies (
  id             uuid primary key default gen_random_uuid(),
  kind           text not null check (kind in ('wrong_shop', 'missing_pieces', 'boxes_not_received')),
  sub_order_id   uuid not null references orders.sub_orders(id),
  org_id         uuid not null references identity.organisations(id),   -- the brand
  franchisee_id  uuid not null references identity.organisations(id),   -- the shop the goods were for
  reported_by_org uuid not null references identity.organisations(id), -- the shop that scanned (differs for wrong_shop)
  box_serials    text[] not null default '{}',
  pieces         text[] not null default '{}',
  note           text,
  raised_by      uuid,
  raised_at      timestamptz not null default now(),
  status         text not null default 'open' check (status in ('open', 'resolved')),
  resolved_by    uuid,
  resolved_at    timestamptz,
  resolution     text
);
create index discrepancies_open on orders.discrepancies (raised_at) where status = 'open';
create index discrepancies_sub on orders.discrepancies (sub_order_id);
alter table orders.discrepancies enable row level security;
create policy discrepancies_visible on orders.discrepancies for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()) or franchisee_id = any (identity.my_org_ids())
         or reported_by_org = any (identity.my_org_ids()));
grant select on orders.discrepancies to authenticated;
grant all on orders.discrepancies to service_role;

alter table orders.sub_orders add column received_at timestamptz;

-- Look at a scanned box before receiving it. Refusals are logged; a box meant for another shop is raised.
-- Returns {ok, reason?} or {ok: true, box, box_no, box_count, brand, sub_order, order_ref, pieces: [...]}.
create or replace function orders.box_for_receiving(shop uuid, box text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare b text := upper(regexp_replace(coalesce(box, ''), '[\s-]', '', 'g')); pb orders.packed_boxes; s orders.sub_orders; bs text;
begin
  if not config.switch_on('inventory.receive_by_box') then raise exception 'Receiving is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or staff can receive goods'; end if;
  select * into pb from orders.packed_boxes where box_serial = b and unpacked_at is null;
  if pb.box_serial is null then
    perform inventory.log_box_refused(b, shop, 'not on any order');
    return jsonb_build_object('ok', false, 'reason', 'This box is not on any of your orders');
  end if;
  select * into s from orders.sub_orders where id = pb.sub_order_id;
  if s.franchisee_id <> shop then
    perform inventory.log_box_refused(b, shop, 'addressed to another shop');
    if not exists (select 1 from orders.discrepancies where kind = 'wrong_shop' and b = any (box_serials) and reported_by_org = shop and status = 'open') then
      insert into orders.discrepancies (kind, sub_order_id, org_id, franchisee_id, reported_by_org, box_serials, note, raised_by)
        values ('wrong_shop', s.id, s.org_id, s.franchisee_id, shop, array[b], 'Box scanned at the wrong shop (possible misdelivery)', auth.uid());
      perform identity.audit(s.org_id, 'box_wrong_shop', 'orders.sub_orders:' || s.id, null, jsonb_build_object('box', b, 'scanned_by_shop', shop));
    end if;
    return jsonb_build_object('ok', false, 'reason', 'This box is addressed to another shop. Do not open it — QAPDA and the brand have been told.');
  end if;
  bs := inventory.box_status(b);
  if bs in ('received', 'opened', 'emptied') then return jsonb_build_object('ok', false, 'reason', 'This box was already received'); end if;
  if bs <> 'dispatched' then return jsonb_build_object('ok', false, 'reason', 'This box has not been dispatched yet'); end if;
  return jsonb_build_object('ok', true, 'box', b, 'box_no', pb.box_no,
    'box_count', (select coalesce(sum(boxes), 0) from orders.order_lines where sub_order_id = s.id),
    'brand', (select name from identity.organisations where id = s.org_id), 'sub_order', s.id, 'order_ref', s.order_id,
    'pieces', inventory.box_contents(b));
end $$;

-- Receive a box. `missing` = pieces the shop says are not in the box (they are not received and are raised).
-- When every box of the brand's part is received, the part is `received`.
create or replace function orders.receive_box(shop uuid, box text, missing text[] default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare b text := upper(regexp_replace(coalesce(box, ''), '[\s-]', '', 'g')); pb orders.packed_boxes; s orders.sub_orders;
        miss text[] := array(select distinct upper(x) from unnest(coalesce(missing, '{}')) x); r jsonb; left_boxes int;
begin
  if not config.switch_on('inventory.receive_by_box') then raise exception 'Receiving is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or staff can receive goods'; end if;
  select * into pb from orders.packed_boxes where box_serial = b and unpacked_at is null;
  if pb.box_serial is null then raise exception 'This box is not on any of your orders'; end if;
  select * into s from orders.sub_orders where id = pb.sub_order_id for update;
  if s.franchisee_id <> shop then raise exception 'This box is addressed to another shop'; end if;
  if s.status <> 'dispatched' then raise exception 'This part of the order is %', s.status; end if;
  r := inventory.receive_box(b, shop, miss);
  if jsonb_array_length(r -> 'missing') > 0 or jsonb_array_length(r -> 'skipped') > 0 then
    insert into orders.discrepancies (kind, sub_order_id, org_id, franchisee_id, reported_by_org, box_serials, pieces, note, raised_by)
      values ('missing_pieces', s.id, s.org_id, shop, shop, array[b],
              miss || array(select x ->> 'serial' from jsonb_array_elements(r -> 'skipped') x),
              case when jsonb_array_length(r -> 'skipped') > 0 then 'Some pieces were not on the way (e.g. voided after packing)' else 'Pieces missing from the box' end,
              auth.uid());
  end if;
  select count(*) into left_boxes from orders.packed_boxes p
    where p.sub_order_id = s.id and p.unpacked_at is null and p.box_serial <> b
      and not inventory.box_received(p.box_serial);
  if left_boxes = 0 then update orders.sub_orders set status = 'received', received_at = now() where id = s.id; end if;
  perform identity.audit(s.org_id, 'box_received', 'orders.sub_orders:' || s.id, null,
    jsonb_build_object('box', b, 'received', jsonb_array_length(r -> 'received'), 'missing', jsonb_array_length(r -> 'missing')));
  return r || jsonb_build_object('boxes_left', left_boxes);
end $$;

-- The shop says the remaining boxes of a brand's part never came (PRD 16.3). Raised once while open.
create or replace function orders.report_boxes_not_received(shop uuid, sub uuid, note text default null) returns int
language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders; boxes text[];
begin
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or staff can do this'; end if;
  select * into s from orders.sub_orders where id = sub;
  if s.id is null or s.franchisee_id <> shop then raise exception 'Order not found'; end if;
  if s.status <> 'dispatched' then raise exception 'This part of the order is %', s.status; end if;
  boxes := array(select p.box_serial::text from orders.packed_boxes p where p.sub_order_id = sub and p.unpacked_at is null
                   and not inventory.box_received(p.box_serial)
                 order by p.box_no);
  if coalesce(array_length(boxes, 1), 0) = 0 then raise exception 'Every box has been received'; end if;
  if exists (select 1 from orders.discrepancies where sub_order_id = sub and kind = 'boxes_not_received' and status = 'open') then
    raise exception 'Already reported — QAPDA is looking into it';
  end if;
  insert into orders.discrepancies (kind, sub_order_id, org_id, franchisee_id, reported_by_org, box_serials, note, raised_by)
    values ('boxes_not_received', sub, s.org_id, shop, shop, boxes, coalesce(nullif(trim(note), ''), 'Boxes not received'), auth.uid());
  perform identity.audit(s.org_id, 'boxes_not_received', 'orders.sub_orders:' || sub, null, jsonb_build_object('boxes', boxes));
  return array_length(boxes, 1);
end $$;

-- Boxes of the shop's orders and whether each was received (for the shop's order screen).
create or replace function orders.my_boxes(shop uuid) returns table (sub_order_id uuid, box_serial text, box_no int, received boolean)
language sql stable security definer set search_path = '' as $$
  select p.sub_order_id, p.box_serial::text, p.box_no,
         inventory.box_received(p.box_serial)
    from orders.packed_boxes p join orders.sub_orders s on s.id = p.sub_order_id
   where s.franchisee_id = shop and p.unpacked_at is null and exists (select 1 from identity.my_active_memberships() a where a.org_id = shop)
   order by p.sub_order_id, p.box_no;
$$;

revoke execute on function inventory.box_contents(text), inventory.receive_box(text, uuid, text[]), inventory.log_box_refused(text, uuid, text), inventory.box_status(text), inventory.box_received(text),
  orders.box_for_receiving(uuid, text), orders.receive_box(uuid, text, text[]), orders.report_boxes_not_received(uuid, uuid, text),
  orders.my_boxes(uuid) from public;
grant execute on function orders.box_for_receiving(uuid, text), orders.receive_box(uuid, text, text[]),
  orders.report_boxes_not_received(uuid, uuid, text), orders.my_boxes(uuid) to authenticated;
grant execute on all functions in schema inventory, orders to service_role;
