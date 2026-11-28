-- 0021 Returns to the brand: Replace and Refund (exit) (PRD 16.5, 18.2, 20.2; decision 0016). Additive.
-- MONEY CODE: an exit refund posts `fee_refund` (half the MRP of accepted pieces, from the fee held); a dispatched return
-- box posts `reverse_freight` when QAPDA has set a freight charge (core/ledger postings.ts). Separate fresh review before merge.
--
-- The shop scans pieces into return boxes (one box per brand). Only its own pieces, in stock, within 30 days of receipt
-- (QR intact = it scans). Sealing makes the box and its label; the shop sends it (reverse freight is the shop's). The
-- brand receives and inspects it: pieces found go back into the brand's stock; pieces missing are raised to QAPDA.
-- Replace: the MRP of accepted pieces becomes replace credit — the shop orders fast sellers of equal value, no money.
-- Refund (exit): the shop is credited half the MRP of accepted pieces from its fee (paid in the weekly settlement).

-- ---------------------------------------------------------------------------------------------------------
-- Ledger: what QAPDA owes on one account (credit − debit). Other modules read balances only through this.
create or replace function ledger.balance(org uuid, account_kind text) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(case when l.side = 'credit' then l.paise else -l.paise end), 0)::bigint
    from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id
   where a.org_id is not distinct from org and a.kind = account_kind
$$;
revoke execute on function ledger.balance(uuid, text) from public;
grant execute on function ledger.balance(uuid, text) to service_role;

-- Replaces 0020: reads the shop's balance through ledger.balance (no direct ledger reads from orders).
create or replace function orders.refill_room(shop uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare fee jsonb; lim bigint; held bigint; way bigint;
begin
  if not (identity.is_qapda_staff() or identity.can_act(shop, array['franchisee_owner'])) then raise exception 'Not allowed'; end if;
  fee := franchise.fee_state(shop);
  lim := (fee ->> 'limit_paise')::bigint;
  held := inventory.stock_on_hand_mrp(shop);
  way := orders.on_the_way_mrp(shop);
  return jsonb_build_object('limit_paise', lim, 'stock_paise', held, 'on_the_way_paise', way, 'free_paise', greatest(lim - held - way, 0),
    'balance_paise', ledger.balance(shop, 'franchisee_payable'), 'tier_id', fee ->> 'tier_id',
    'first_done', exists (select 1 from orders.b2b_orders where org_id = shop and kind = 'first' and status <> 'cancelled'));
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Inventory
-- A new serial (same alphabet and check character as core/inventory-qr), never used before.
create or replace function inventory.new_serial() returns text
language plpgsql volatile set search_path = '' as $$
declare a text := '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'; body text; c int; s text;
begin
  loop
    body := (select string_agg(substr(a, 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 9));
    for c in 1..32 loop
      s := body || substr(a, c, 1);
      exit when inventory.serial_valid(s);
    end loop;
    if not exists (select 1 from inventory.pieces where serial = s) and not exists (select 1 from inventory.boxes where serial = s) then return s; end if;
  end loop;
end $$;

-- Can this piece go back to its brand? {ok, reason?, brand, sku, mrp}
create or replace function inventory.piece_returnable(shop uuid, piece text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare p inventory.pieces;
begin
  select * into p from inventory.pieces where serial = piece;
  if p.serial is null then return jsonb_build_object('ok', false, 'reason', 'This code is not a QAPDA piece'); end if;
  if p.holder_org_id is distinct from shop then return jsonb_build_object('ok', false, 'reason', 'This piece is not in your stock'); end if;
  if p.status <> 'received' then return jsonb_build_object('ok', false, 'reason', 'This piece is ' || p.status || ' — it cannot be returned'); end if;
  if p.received_at is null or p.received_at <= now() - interval '30 days' then return jsonb_build_object('ok', false, 'reason', 'Past the 30-day return window'); end if;
  return jsonb_build_object('ok', true, 'serial', p.serial, 'brand_id', p.org_id, 'sku', catalog.sku_label(p.sku_id));
end $$;

-- Pack: the pieces leave the shop's sellable stock (status 'returned', still held by the shop until the brand receives).
create or replace function inventory.pack_return_box(shop uuid, brand uuid, serials text[]) returns text
language plpgsql security definer set search_path = '' as $$
declare box text := inventory.new_serial(); bad text;
begin
  perform 1 from inventory.pieces where serial = any (serials) order by serial for update;
  select x into bad from unnest(serials) x where not (inventory.piece_returnable(shop, x) ->> 'ok')::boolean limit 1;
  if bad is not null then raise exception '%: %', bad, inventory.piece_returnable(shop, bad) ->> 'reason'; end if;
  if exists (select 1 from inventory.pieces where serial = any (serials) and org_id <> brand) then raise exception 'One return box per brand'; end if;
  insert into inventory.boxes (serial, org_id, kind, status, addressed_to, box_no, box_count) values (box, shop, 'return', 'sealed', brand, 1, 1);
  update inventory.pieces set status = 'returned', box_serial = box where serial = any (serials);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at)
    select x, box, shop, auth.uid(), 'retailer_return', 'accepted', 'store-os', now() from unnest(serials) x;
  return box;
end $$;

-- Undo before sending: pieces back on the shelf.
create or replace function inventory.unpack_return_box(box text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update inventory.pieces set status = 'received', box_serial = null where box_serial = box and status = 'returned';
  update inventory.boxes set status = 'emptied' where serial = box and kind = 'return';
end $$;

create or replace function inventory.send_return_box(box text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update inventory.boxes set status = 'dispatched' where serial = box and kind = 'return' and status = 'sealed';
  if not found then raise exception 'This return box is not ready to send'; end if;
end $$;

-- The brand receives the box: pieces found go back into its stock (to sell again); returns {found, missing, found_mrp}.
create or replace function inventory.receive_return_box(box text, brand uuid, found_pieces text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare b inventory.boxes; inbox text[]; ok text[]; miss text[]; mrp bigint; c record;
begin
  select * into b from inventory.boxes where serial = box for update;
  if b.serial is null or b.kind <> 'return' or b.addressed_to <> brand then raise exception 'Return box not found'; end if;
  if b.status <> 'dispatched' then raise exception 'This return box is %', b.status; end if;
  inbox := array(select serial::text from inventory.pieces where box_serial = box and status = 'returned');
  ok := array(select x from unnest(inbox) x where x = any (found_pieces));
  miss := array(select x from unnest(inbox) x where not (x = any (found_pieces)));
  select coalesce(sum(k.mrp_paise), 0) into mrp from inventory.pieces p join catalog.skus k on k.id = p.sku_id where p.serial = any (ok);
  for c in select sku_id, count(*)::int n from inventory.pieces where serial = any (ok) group by sku_id loop
    perform catalog.return_stock(c.sku_id, c.n);
  end loop;
  update inventory.pieces set status = 'printed', holder_org_id = null, box_serial = null, received_at = null where serial = any (ok);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    select x, box, brand, auth.uid(), 'retailer_return', case when x = any (ok) then 'accepted' else 'rejected' end,
           case when x = any (ok) then 'received by brand' else 'missing from return box' end, 'brand-panel', now() from unnest(inbox) x;
  update inventory.boxes set status = 'inspected' where serial = box;
  return jsonb_build_object('found', to_jsonb(ok), 'missing', to_jsonb(miss), 'found_mrp', mrp);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Orders: the return record, replace credit, replace orders.
create table orders.returns (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null references identity.organisations(id),   -- the shop
  brand_id       uuid not null references identity.organisations(id),
  purpose        text not null check (purpose in ('replace', 'exit')),
  box_serial     text not null unique,
  pieces         text[] not null,
  mrp_paise      bigint not null,                                         -- MRP of the pieces packed
  status         text not null default 'packed' check (status in ('packed', 'sent', 'inspected', 'cancelled')),
  freight_paise  bigint,
  accepted       text[],
  missing        text[],
  accepted_mrp   bigint,
  refund_paise   bigint,                                                  -- exit: half the accepted MRP
  created_by     uuid not null,
  created_at     timestamptz not null default now(),
  sent_at        timestamptz,
  inspected_by   uuid,
  inspected_at   timestamptz
);
create index returns_shop on orders.returns (org_id, created_at desc);
create index returns_brand on orders.returns (brand_id, status);
alter table orders.returns enable row level security;
create policy returns_visible on orders.returns for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()) or brand_id = any (identity.my_org_ids()));
grant select on orders.returns to authenticated;
grant all on orders.returns to service_role;

alter table orders.discrepancies drop constraint discrepancies_kind_check;
alter table orders.discrepancies add constraint discrepancies_kind_check check (kind in ('wrong_shop', 'missing_pieces', 'boxes_not_received', 'return_missing'));
alter table orders.discrepancies alter column sub_order_id drop not null;
alter table orders.discrepancies add column return_id uuid references orders.returns(id);

alter table orders.b2b_orders drop constraint b2b_orders_kind_check;
alter table orders.b2b_orders add constraint b2b_orders_kind_check check (kind in ('first', 'refill', 'replace'));

-- Check a piece before it goes into a return box (the shop's screen).
create or replace function orders.check_return_piece(shop uuid, piece text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not config.switch_on('orders.returns') then raise exception 'Returns are not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can pack returns'; end if;
  return inventory.piece_returnable(shop, upper(regexp_replace(coalesce(piece, ''), '[\s-]', '', 'g')))
    || jsonb_build_object('brand', (select name from identity.organisations where id = (inventory.piece_returnable(shop, upper(regexp_replace(coalesce(piece, ''), '[\s-]', '', 'g'))) ->> 'brand_id')::uuid));
end $$;

-- Pack the scanned pieces: one return box per brand. Owner only (it moves stock out and costs freight).
create or replace function orders.pack_returns(shop uuid, pieces text[], why text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(pieces, '{}')) x); b record; box text; rid uuid; out jsonb := '[]'; mrp bigint;
begin
  if not config.switch_on('orders.returns') then raise exception 'Returns are not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner can send goods back'; end if;
  if why not in ('replace', 'exit') then raise exception 'Choose Replace or Refund (exit)'; end if;
  if coalesce(array_length(ps, 1), 0) = 0 then raise exception 'Scan the pieces going back'; end if;
  if coalesce(array_length(pieces, 1), 0) <> array_length(ps, 1) then raise exception 'A piece was scanned twice'; end if;
  for b in select (inventory.piece_returnable(shop, x) ->> 'brand_id')::uuid brand, array_agg(x order by x) xs from unnest(ps) x group by 1 loop
    if b.brand is null then raise exception 'A piece cannot be returned: %', (select inventory.piece_returnable(shop, y) ->> 'reason' from unnest(b.xs) y limit 1); end if;
    select coalesce(sum((inventory.piece_returnable(shop, y) -> 'sku' ->> 'mrp_paise')::bigint), 0) into mrp from unnest(b.xs) y;
    box := inventory.pack_return_box(shop, b.brand, b.xs);
    insert into orders.returns (org_id, brand_id, purpose, box_serial, pieces, mrp_paise, created_by)
      values (shop, b.brand, why, box, b.xs, mrp, auth.uid()) returning id into rid;
    out := out || jsonb_build_object('return', rid, 'box', box, 'brand', (select name from identity.organisations where id = b.brand), 'pieces', array_length(b.xs, 1), 'mrp_paise', mrp);
  end loop;
  perform identity.audit(shop, 'return_packed', 'orders.returns', null, jsonb_build_object('purpose', why, 'boxes', out));
  return out;
end $$;

create or replace function orders.cancel_return(ret uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare r orders.returns;
begin
  select * into r from orders.returns where id = ret for update;
  if r.id is null or not identity.can_act(r.org_id, array['franchisee_owner']) then raise exception 'Return not found'; end if;
  if r.status <> 'packed' then raise exception 'This return is already %', r.status; end if;
  perform inventory.unpack_return_box(r.box_serial);
  update orders.returns set status = 'cancelled' where id = ret;
end $$;

-- The shop sends the box. Reverse freight is the shop's (PRD 18.2): QAPDA's charge per return box, if set, is debited.
create or replace function orders.send_return(ret uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare r orders.returns; fr bigint := coalesce((select (value ->> 'paise')::bigint from config.settings where key = 'reverse_freight_per_box'), 0);
begin
  select * into r from orders.returns where id = ret for update;
  if r.id is null or not identity.can_act(r.org_id, array['franchisee_owner']) then raise exception 'Return not found'; end if;
  if r.status <> 'packed' then raise exception 'This return is already %', r.status; end if;
  perform inventory.send_return_box(r.box_serial);
  update orders.returns set status = 'sent', sent_at = now(), freight_paise = fr where id = ret;
  if fr > 0 then   -- core/ledger reverseFreight
    perform ledger.post_entry('reverse_freight', 'return-freight:' || ret, now(), null, 'Reverse freight, return box ' || r.box_serial, jsonb_build_array(
      jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', fr),
      jsonb_build_object('org_id', null, 'account', 'qapda_logistics_recovery', 'side', 'credit', 'paise', fr)));
  end if;
  perform identity.audit(r.org_id, 'return_sent', 'orders.returns:' || ret, null, jsonb_build_object('box', r.box_serial, 'freight_paise', fr));
end $$;

-- The brand inspects the box: found pieces back to its stock; missing raised; replace credit or exit refund.
create or replace function orders.inspect_return(ret uuid, found_pieces text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r orders.returns; res jsonb; fs text[] := array(select upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(found_pieces, '{}')) x);
        held bigint; refund bigint := 0;
begin
  select * into r from orders.returns where id = ret for update;
  if r.id is null or not identity.can_act(r.brand_id, array['brand_owner', 'packing']) then raise exception 'Return not found'; end if;
  if r.status <> 'sent' then raise exception 'This return is %', r.status; end if;
  res := inventory.receive_return_box(r.box_serial, r.brand_id, fs);
  if r.purpose = 'exit' and (res ->> 'found_mrp')::bigint > 0 then
    -- core/ledger feeRefund: half the MRP of goods returned, never more than the fee still held.
    held := ledger.balance(r.org_id, 'franchisee_fee_held');
    refund := least((res ->> 'found_mrp')::bigint / 2, held);
    if refund > 0 then
      perform ledger.post_entry('fee_refund', 'return-refund:' || ret, now(), null, 'Exit refund, return box ' || r.box_serial, jsonb_build_array(
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', refund),
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', refund)));
    end if;
  end if;
  update orders.returns set status = 'inspected', inspected_by = auth.uid(), inspected_at = now(),
    accepted = array(select jsonb_array_elements_text(res -> 'found')), missing = array(select jsonb_array_elements_text(res -> 'missing')),
    accepted_mrp = (res ->> 'found_mrp')::bigint, refund_paise = refund where id = ret;
  if jsonb_array_length(res -> 'missing') > 0 then
    insert into orders.discrepancies (kind, return_id, org_id, franchisee_id, reported_by_org, box_serials, pieces, note, raised_by)
      values ('return_missing', ret, r.brand_id, r.org_id, r.brand_id, array[r.box_serial], array(select jsonb_array_elements_text(res -> 'missing')),
              'Pieces missing from a return box', auth.uid());
  end if;
  perform identity.audit(r.brand_id, 'return_inspected', 'orders.returns:' || ret, null, res || jsonb_build_object('refund_paise', refund));
  return res || jsonb_build_object('refund_paise', refund, 'purpose', r.purpose);
end $$;

-- Replace credit: MRP of accepted replace returns not yet spent on replace orders.
create or replace function orders.replace_credit(shop uuid) returns bigint
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or identity.can_act(shop, array['franchisee_owner'])) then raise exception 'Not allowed'; end if;
  return coalesce((select sum(accepted_mrp) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
       - coalesce((select sum(total_mrp_paise) from orders.b2b_orders where org_id = shop and kind = 'replace' and status <> 'cancelled'), 0);
end $$;

-- Replace order: fast sellers of equal value — no money (PRD 18.2). Within the replace credit and the free limit.
create or replace function orders.place_replace(franchisee uuid, lines jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare credit bigint; r jsonb; ord uuid; total bigint;
begin
  if not config.switch_on('orders.returns') then raise exception 'Returns are not open yet'; end if;
  credit := orders.replace_credit(franchisee);
  if credit <= 0 then raise exception 'No replace credit — send slow pieces back first'; end if;
  r := orders.place_refill_like(franchisee, lines, 'replace');
  ord := (r ->> 'order')::uuid; total := (r ->> 'total_mrp_paise')::bigint;
  if total > credit then
    raise exception 'This replace order is % at MRP; your replace credit is %', '₹' || to_char(total / 100.0, 'FM99,99,99,990.00'), '₹' || to_char(credit / 100.0, 'FM99,99,99,990.00');
  end if;
  return ord;
end $$;

-- Shared builder for refill-like orders without payment (replace). Same box rules, stock holding and free-limit check.
create or replace function orders.place_refill_like(franchisee uuid, lines jsonb, order_kind text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  room jsonb; total bigint := 0; ord uuid; sub uuid; line uuid; l jsonb; unit jsonb; brand uuid;
  problem text; c record; boxes int; box_mrp bigint; sub_ids jsonb := '{}'::jsonb; pieces int; taken jsonb; box_contents jsonb;
begin
  if not identity.can_act(franchisee, array['franchisee_owner']) then raise exception 'Only the owner of an approved shop can order'; end if;
  room := orders.refill_room(franchisee);
  if jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'The cart is empty'; end if;
  perform catalog.lock_skus(array(select (c2 ->> 'sku_id')::uuid from jsonb_array_elements(lines) x, jsonb_array_elements(x -> 'contents') c2));
  insert into orders.b2b_orders (org_id, kind, status, total_mrp_paise, limit_paise, placed_by, pay_paise, paid_at)
    values (franchisee, order_kind, 'placed', 1, (room ->> 'limit_paise')::bigint, auth.uid(), 0, now()) returning id into ord;
  for l in select * from jsonb_array_elements(lines) loop
    unit := catalog.unit_for_order((l ->> 'unit_id')::uuid);
    if unit is null or not (unit ->> 'available')::boolean then raise exception 'A product in your cart is no longer available'; end if;
    brand := (unit ->> 'brand_id')::uuid;
    boxes := (l ->> 'boxes')::int;
    if boxes is null or boxes <= 0 then raise exception '%: number of boxes must be at least 1', unit ->> 'code'; end if;
    problem := catalog.box_problem((unit ->> 'unit_id')::uuid, l -> 'contents');
    if problem is not null then raise exception '% (%): %', unit ->> 'product_name', unit ->> 'code', problem; end if;
    if not sub_ids ? brand::text then
      insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces, total_pay_paise)
        values (ord, brand, franchisee, 'placed', 0, 0, 0, 0) returning id into sub;
      sub_ids := sub_ids || jsonb_build_object(brand::text, sub);
    end if;
    sub := (sub_ids ->> brand::text)::uuid;
    box_mrp := catalog.box_mrp(l -> 'contents');
    select coalesce(sum((x ->> 'qty')::int), 0) into pieces from jsonb_array_elements(l -> 'contents') x;
    insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, unit_name, product_id, product_name, boxes, pieces_per_box, contents, box_mrp_paise, line_mrp_paise)
      values (sub, brand, (unit ->> 'unit_id')::uuid, unit ->> 'code', unit ->> 'name', (unit ->> 'product_id')::uuid, unit ->> 'product_name', boxes, pieces, '[]'::jsonb, box_mrp, box_mrp * boxes)
      returning id into line;
    box_contents := '[]'::jsonb;
    for c in select (x ->> 'sku_id')::uuid sku, sum((x ->> 'qty')::int) qty from jsonb_array_elements(l -> 'contents') x group by 1 loop
      taken := catalog.take_stock(c.sku, (c.qty * boxes)::int);
      insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise, refill_price_paise)
        values (line, sub, brand, c.sku, taken ->> 'code', c.qty * boxes, (taken ->> 'mrp_paise')::bigint, (taken ->> 'brand_rate_paise')::bigint, 0);
      box_contents := box_contents || jsonb_build_object('sku_id', c.sku, 'code', taken ->> 'code', 'colour', taken ->> 'colour', 'size', taken ->> 'size', 'qty', c.qty);
    end loop;
    update orders.order_lines set contents = box_contents where id = line;
    total := total + box_mrp * boxes;
  end loop;
  if total > (room ->> 'free_paise')::bigint then
    raise exception 'This order is % at MRP; you have % free in your limit', '₹' || to_char(total / 100.0, 'FM99,99,99,990.00'), '₹' || to_char((room ->> 'free_paise')::bigint / 100.0, 'FM99,99,99,990.00');
  end if;
  update orders.b2b_orders set total_mrp_paise = total where id = ord;
  update orders.sub_orders s set
    total_mrp_paise = (select coalesce(sum(qty * mrp_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    total_brand_paise = (select coalesce(sum(qty * brand_rate_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    pieces = (select coalesce(sum(qty), 0) from orders.line_skus x where x.sub_order_id = s.id)
  where s.order_id = ord;
  perform identity.audit(franchisee, order_kind || '_placed', 'orders.b2b_orders:' || ord, null, jsonb_build_object('total_mrp_paise', total));
  return jsonb_build_object('order', ord, 'total_mrp_paise', total);
end $$;

revoke execute on function inventory.new_serial(), inventory.piece_returnable(uuid, text), inventory.pack_return_box(uuid, uuid, text[]),
  inventory.unpack_return_box(text), inventory.send_return_box(text), inventory.receive_return_box(text, uuid, text[]),
  orders.check_return_piece(uuid, text), orders.pack_returns(uuid, text[], text), orders.cancel_return(uuid), orders.send_return(uuid),
  orders.inspect_return(uuid, text[]), orders.replace_credit(uuid), orders.place_replace(uuid, jsonb), orders.place_refill_like(uuid, jsonb, text) from public;
grant execute on function orders.check_return_piece(uuid, text), orders.pack_returns(uuid, text[], text), orders.cancel_return(uuid), orders.send_return(uuid),
  orders.inspect_return(uuid, text[]), orders.replace_credit(uuid), orders.place_replace(uuid, jsonb) to authenticated;
grant execute on all functions in schema orders, inventory to service_role;

-- Reverse freight per return box (QAPDA staff set it; none until set).
create or replace function config.set_setting(setting_key text, setting_value jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare old jsonb;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change settings'; end if;
  if setting_key not in ('qapda_bank_account', 'payment_gateway', 'reverse_freight_per_box') then raise exception 'Unknown setting'; end if;
  if setting_key = 'qapda_bank_account' and not (setting_value ? 'account_name' and setting_value ? 'account_number' and setting_value ? 'ifsc') then
    raise exception 'Bank details need account name, account number and IFSC';
  end if;
  if setting_key = 'payment_gateway' and not (setting_value ->> 'mode' in ('mock', 'razorpay', 'off')
       and (setting_value ->> 'fee_bps') ~ '^[0-9]{1,4}$' and (setting_value ->> 'fee_bps')::int <= 1000) then
    raise exception 'Gateway needs mode (mock, razorpay or off) and a fee between 0 and 10%%';
  end if;
  if setting_key = 'reverse_freight_per_box' and not ((setting_value ->> 'paise') ~ '^[0-9]{1,7}$') then
    raise exception 'Reverse freight must be an amount in paise';
  end if;
  select value into old from config.settings where key = setting_key;
  insert into config.settings (key, value, updated_by) values (setting_key, setting_value, auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  perform identity.audit(null, 'setting_change', 'config.settings:' || setting_key, old, setting_value);
end $$;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('orders.returns', null, false, 'Store OS: send goods back (Replace / Refund on exit); Brand Panel: receive and inspect returns; replace orders');
