-- 0026 Tier upgrade = re-onboarding (PRD 18.3; decision 0021). Additive. Posts no money (the top-up is paid and posted as
-- a fee claim, migration 0013; the upgrade order is goods against the fee, like the first order; brands are paid at day 30
-- out of the fee).
-- After an upgrade top-up T is confirmed, the shop must place an upgrade order worth 2 × T at MRP (95%–105%, as the first
-- order, decision 0010), within its free limit (existing stock counts toward the new limit). Refill, Replace and Refund are
-- paused until it is placed.

-- Franchise: confirmed upgrade top-ups (franchise owns fee claims).
create or replace function franchise.upgrade_topups(franchisee uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(amount_paise), 0)::bigint from franchise.fee_claims where org_id = franchisee and kind = 'upgrade' and status = 'confirmed'
$$;
revoke execute on function franchise.upgrade_topups(uuid) from public;
grant execute on function franchise.upgrade_topups(uuid) to service_role;

alter table orders.b2b_orders drop constraint b2b_orders_kind_check;
alter table orders.b2b_orders add constraint b2b_orders_kind_check check (kind in ('first', 'refill', 'replace', 'upgrade'));

-- Upgrade order still to place, at MRP: 2 × confirmed top-ups − upgrade orders placed (not cancelled).
create or replace function orders.upgrade_due(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select greatest(2 * franchise.upgrade_topups(shop)
    - coalesce((select sum(total_mrp_paise) from orders.b2b_orders where org_id = shop and kind = 'upgrade' and status <> 'cancelled'), 0), 0)::bigint
$$;

-- Place the upgrade order: 95%–105% of what is due, within the free limit, no payment.
create or replace function orders.place_upgrade(franchisee uuid, lines jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare due bigint := orders.upgrade_due(franchisee); r jsonb; total bigint;
begin
  if not config.switch_on('orders.upgrade') then raise exception 'Upgrade orders are not open yet'; end if;
  if due <= 0 then raise exception 'No upgrade order is due'; end if;
  r := orders.place_refill_like(franchisee, lines, 'upgrade');
  total := (r ->> 'total_mrp_paise')::bigint;
  if total * 100 < due * 95 then
    raise exception 'Your upgrade order must be at least 95%% of % (2 × your top-up): add goods worth % more at MRP',
      '₹' || to_char(due / 100.0, 'FM99,99,99,990'), '₹' || to_char(ceil((due * 95 / 100.0 - total) / 100.0), 'FM99,99,99,990');
  end if;
  if total * 100 > due * 105 then
    raise exception 'Your upgrade order can be at most 105%% of %: remove goods worth % at MRP',
      '₹' || to_char(due / 100.0, 'FM99,99,99,990'), '₹' || to_char(ceil((total - due * 105 / 100.0) / 100.0), 'FM99,99,99,990');
  end if;
  return (r ->> 'order')::uuid;
end $$;

-- Replace 0021/0022 versions: paused while an upgrade order is due; the room shows what is due.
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
    'balance_paise', ledger.balance(shop, 'franchisee_payable'), 'tier_id', fee ->> 'tier_id', 'upgrade_due_paise', orders.upgrade_due(shop),
    'first_done', exists (select 1 from orders.b2b_orders where org_id = shop and kind = 'first' and status <> 'cancelled'));
end $$;

create or replace function orders.place_refill(franchisee uuid, lines jsonb, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  room jsonb; total bigint := 0; pay bigint := 0; ord uuid; sub uuid; line uuid; l jsonb; unit jsonb; brand uuid; tier uuid;
  problem text; c record; boxes int; box_mrp bigint; sub_ids jsonb := '{}'::jsonb; pieces int; taken jsonb; box_contents jsonb; rp jsonb; p jsonb;
begin
  if not config.switch_on('orders.refill') then raise exception 'Refill is not open yet'; end if;
  if not identity.can_act(franchisee, array['franchisee_owner']) then raise exception 'Only the owner of an approved shop can refill'; end if;
  if pay_method not in ('upi', 'card', 'balance') then raise exception 'Choose UPI, card or your QAPDA balance'; end if;
  room := orders.refill_room(franchisee);
  if orders.upgrade_due(franchisee) > 0 then raise exception 'Place your upgrade order first — refill is paused until then'; end if;
  if settle.refill_blocked(franchisee) then raise exception 'Refill is blocked until your overdue amount with QAPDA is paid (My money)'; end if;
  if not (room ->> 'first_done')::boolean then raise exception 'Place your first order first'; end if;
  if exists (select 1 from orders.b2b_orders where org_id = franchisee and status = 'awaiting_payment') then
    raise exception 'A refill is waiting for payment — pay or cancel it first';
  end if;
  if jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'The cart is empty'; end if;
  tier := (room ->> 'tier_id')::uuid;
  perform catalog.lock_skus(array(select (c2 ->> 'sku_id')::uuid from jsonb_array_elements(lines) x, jsonb_array_elements(x -> 'contents') c2));
  insert into orders.b2b_orders (org_id, kind, status, total_mrp_paise, limit_paise, placed_by, pay_method)
    values (franchisee, 'refill', 'awaiting_payment', 1, (room ->> 'limit_paise')::bigint, auth.uid(), pay_method) returning id into ord;

  for l in select * from jsonb_array_elements(lines) loop
    unit := catalog.unit_for_order((l ->> 'unit_id')::uuid);
    if unit is null or not (unit ->> 'available')::boolean then raise exception 'A product in your cart is no longer available'; end if;
    brand := (unit ->> 'brand_id')::uuid;
    boxes := (l ->> 'boxes')::int;
    if boxes is null or boxes <= 0 then raise exception '%: number of boxes must be at least 1', unit ->> 'code'; end if;
    problem := catalog.box_problem((unit ->> 'unit_id')::uuid, l -> 'contents');
    if problem is not null then raise exception '% (%): %', unit ->> 'product_name', unit ->> 'code', problem; end if;
    if not sub_ids ? brand::text then
      insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces)
        values (ord, brand, franchisee, 'awaiting_payment', 0, 0, 0) returning id into sub;
      sub_ids := sub_ids || jsonb_build_object(brand::text, sub);
    end if;
    sub := (sub_ids ->> brand::text)::uuid;
    box_mrp := catalog.box_mrp(l -> 'contents');
    select coalesce(sum((x ->> 'qty')::int), 0) into pieces from jsonb_array_elements(l -> 'contents') x;
    insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, unit_name, product_id, product_name, boxes, pieces_per_box,
                                    contents, box_mrp_paise, line_mrp_paise)
      values (sub, brand, (unit ->> 'unit_id')::uuid, unit ->> 'code', unit ->> 'name', (unit ->> 'product_id')::uuid, unit ->> 'product_name',
              boxes, pieces, '[]'::jsonb, box_mrp, box_mrp * boxes) returning id into line;
    box_contents := '[]'::jsonb;
    for c in select (x ->> 'sku_id')::uuid sku, sum((x ->> 'qty')::int) qty from jsonb_array_elements(l -> 'contents') x group by 1 loop
      taken := catalog.take_stock(c.sku, (c.qty * boxes)::int);
      rp := catalog.refill_price(c.sku, franchisee, tier);
      insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise, margin_bps, margin_scope, refill_price_paise)
        values (line, sub, brand, c.sku, taken ->> 'code', c.qty * boxes, (taken ->> 'mrp_paise')::bigint, (taken ->> 'brand_rate_paise')::bigint,
                (rp ->> 'margin_bps')::int, rp ->> 'margin_scope', (rp ->> 'refill_price_paise')::bigint);
      box_contents := box_contents || jsonb_build_object('sku_id', c.sku, 'code', taken ->> 'code', 'colour', taken ->> 'colour', 'size', taken ->> 'size', 'qty', c.qty);
      pay := pay + c.qty * boxes * (rp ->> 'refill_price_paise')::bigint;
    end loop;
    update orders.order_lines set contents = box_contents where id = line;
    total := total + box_mrp * boxes;
  end loop;

  if total > (room ->> 'free_paise')::bigint then
    raise exception 'This refill is % at MRP; you have % free in your limit (limit − stock on your shelf − goods on the way)',
      '₹' || to_char(total / 100.0, 'FM99,99,99,990.00'), '₹' || to_char((room ->> 'free_paise')::bigint / 100.0, 'FM99,99,99,990.00');
  end if;
  update orders.b2b_orders set total_mrp_paise = total, pay_paise = pay where id = ord;
  update orders.sub_orders s set
    total_mrp_paise = (select coalesce(sum(qty * mrp_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    total_brand_paise = (select coalesce(sum(qty * brand_rate_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    total_pay_paise = (select coalesce(sum(qty * refill_price_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    pieces = (select coalesce(sum(qty), 0) from orders.line_skus x where x.sub_order_id = s.id)
  where s.order_id = ord;
  perform identity.audit(franchisee, 'refill_placed', 'orders.b2b_orders:' || ord, null,
    jsonb_build_object('total_mrp_paise', total, 'pay_paise', pay, 'method', pay_method));
  if pay_method = 'balance' then
    if (room ->> 'balance_paise')::bigint < pay then
      raise exception 'Your QAPDA balance is % — not enough for %', '₹' || to_char((room ->> 'balance_paise')::bigint / 100.0, 'FM99,99,99,990.00'),
        '₹' || to_char(pay / 100.0, 'FM99,99,99,990.00');
    end if;
    perform orders.refill_paid(ord, null, pay);
    return jsonb_build_object('order', ord, 'status', 'placed', 'pay_paise', pay, 'total_mrp_paise', total);
  end if;
  p := payments.start(franchisee, 'refill', ord, pay, pay_method);
  update orders.b2b_orders set payment_id = (p ->> 'id')::uuid where id = ord;
  return jsonb_build_object('order', ord, 'status', 'awaiting_payment', 'pay_paise', pay, 'total_mrp_paise', total, 'payment', p);
end $$;

create or replace function orders.place_replace(franchisee uuid, lines jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare credit bigint; r jsonb; ord uuid; total bigint;
begin
  if not config.switch_on('orders.returns') then raise exception 'Returns are not open yet'; end if;
  if orders.upgrade_due(franchisee) > 0 then raise exception 'Place your upgrade order first — replace is paused until then'; end if;
  credit := orders.replace_credit(franchisee);
  if credit <= 0 then raise exception 'No replace credit — send slow pieces back first'; end if;
  r := orders.place_refill_like(franchisee, lines, 'replace');
  ord := (r ->> 'order')::uuid; total := (r ->> 'total_mrp_paise')::bigint;
  if total > credit then
    raise exception 'This replace order is % at MRP; your replace credit is %', '₹' || to_char(total / 100.0, 'FM99,99,99,990.00'), '₹' || to_char(credit / 100.0, 'FM99,99,99,990.00');
  end if;
  return ord;
end $$;

create or replace function orders.pack_returns(shop uuid, pieces text[], why text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(pieces, '{}')) x); b record; box text; rid uuid; out jsonb := '[]'; mrp bigint;
begin
  if not config.switch_on('orders.returns') then raise exception 'Returns are not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner can send goods back'; end if;
  if orders.upgrade_due(shop) > 0 then raise exception 'Place your upgrade order first — replace and refund are paused until then'; end if;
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

revoke execute on function orders.upgrade_due(uuid), orders.place_upgrade(uuid, jsonb) from public;
grant execute on function orders.upgrade_due(uuid), orders.place_upgrade(uuid, jsonb) to authenticated;
grant execute on all functions in schema orders to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('orders.upgrade', null, false, 'Store OS: compulsory upgrade order (2 × top-up) after a tier upgrade; refill / replace / refund paused until placed');
