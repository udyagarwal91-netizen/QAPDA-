-- 0020 Refill orders (PRD 17.1–17.2, 18.2, 20.2; Param 26 Nov 2026: any product, within the purchase limit, paid only
-- through the payment gateway; decision 0015). Additive.
-- MONEY CODE: a paid refill posts `refill_paid`; a paid part cancelled before dispatch posts `refill_cancelled`
-- (core/ledger postings.ts). Needs a separate fresh review before merge (CLAUDE.md rule 8).
--
-- The shop orders any live products in whole boxes; the total at MRP must fit in its free limit
-- (2 × fee − brand stock on its shelf − goods ordered and not yet received). Each piece is priced MRP − the shop's refill
-- margin (most specific setting wins, locked on the order). The order waits for payment (UPI / card through the gateway,
-- or the shop's balance with QAPDA); brands see it to pack only once paid.

-- ---------------------------------------------------------------------------------------------------------
alter table orders.b2b_orders drop constraint b2b_orders_kind_check;
alter table orders.b2b_orders add constraint b2b_orders_kind_check check (kind in ('first', 'refill'));
alter table orders.b2b_orders drop constraint b2b_orders_status_check;
alter table orders.b2b_orders add constraint b2b_orders_status_check check (status in ('awaiting_payment', 'placed', 'cancelled', 'closed'));
alter table orders.b2b_orders add column pay_paise bigint;          -- refill: what the shop pays (sum of refill prices)
alter table orders.b2b_orders add column pay_method text check (pay_method in ('upi', 'card', 'balance'));
alter table orders.b2b_orders add column payment_id uuid;
alter table orders.b2b_orders add column paid_at timestamptz;
alter table orders.sub_orders drop constraint sub_orders_status_check;
alter table orders.sub_orders add constraint sub_orders_status_check
  check (status in ('awaiting_payment', 'placed', 'packing', 'dispatched', 'received', 'cancelled'));
alter table orders.sub_orders add column total_pay_paise bigint;    -- refill: the shop's payment for this brand's part
alter table orders.line_skus add column margin_bps integer;          -- refill: the shop's margin, locked
alter table orders.line_skus add column margin_scope text;
alter table orders.line_skus add column refill_price_paise bigint;   -- refill: MRP − margin, per piece

alter table payments.payments drop constraint payments_purpose_check;
alter table payments.payments add constraint payments_purpose_check check (purpose in ('pos_sale', 'refill'));

-- ---------------------------------------------------------------------------------------------------------
-- Catalog: the refill price of a SKU for a shop (rates are the catalog's; PRD 17.2).
create or replace function catalog.refill_price(sku uuid, retailer uuid, tier uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare k catalog.skus; p catalog.products; m record; margin bigint;
begin
  select * into k from catalog.skus where id = sku;
  select * into p from catalog.products where id = k.product_id;
  select * into m from catalog.refill_margin(retailer, tier, p.category, k.org_id);
  margin := (k.mrp_paise * m.bps + 5000) / 10000;            -- core/ledger pctOf
  return jsonb_build_object('mrp_paise', k.mrp_paise, 'brand_rate_paise', k.brand_rate_paise, 'margin_bps', m.bps, 'margin_scope', m.scope,
                            'refill_price_paise', k.mrp_paise - margin);
end $$;
revoke execute on function catalog.refill_price(uuid, uuid, uuid) from public;
grant execute on function catalog.refill_price(uuid, uuid, uuid) to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- MRP of the pieces in these boxes that have already reached the shop (no longer "on the way").
create or replace function inventory.received_mrp(boxes text[]) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(k.mrp_paise), 0)::bigint from inventory.pieces p join catalog.skus k on k.id = p.sku_id
   where p.box_serial = any (boxes) and p.status not in ('packed', 'dispatched')
$$;

-- Goods ordered and not yet on the shelf, at MRP: open parts not yet dispatched, plus dispatched pieces not received.
create or replace function orders.on_the_way_mrp(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce((select sum(s.total_mrp_paise) from orders.sub_orders s
                    where s.franchisee_id = shop and s.status in ('awaiting_payment', 'placed', 'packing')), 0)
       + coalesce((select sum(x.qty * x.mrp_paise) from orders.line_skus x join orders.sub_orders s on s.id = x.sub_order_id
                    where s.franchisee_id = shop and s.status = 'dispatched'), 0)
       - coalesce((select sum(inventory.received_mrp(array(select box_serial::text from orders.packed_boxes where sub_order_id = s.id and unpacked_at is null)))
                     from orders.sub_orders s where s.franchisee_id = shop and s.status = 'dispatched'), 0)
$$;

-- The shop's refill room: limit, stock on the shelf, on the way, free.
create or replace function orders.refill_room(shop uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare fee jsonb; lim bigint; held bigint; way bigint; bal bigint;
begin
  if not (identity.is_qapda_staff() or identity.can_act(shop, array['franchisee_owner'])) then raise exception 'Not allowed'; end if;
  fee := franchise.fee_state(shop);
  lim := (fee ->> 'limit_paise')::bigint;
  held := inventory.stock_on_hand_mrp(shop);
  way := orders.on_the_way_mrp(shop);
  select coalesce(sum(case when l.side = 'credit' then l.paise else -l.paise end), 0) into bal
    from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id where a.org_id = shop and a.kind = 'franchisee_payable';
  return jsonb_build_object('limit_paise', lim, 'stock_paise', held, 'on_the_way_paise', way, 'free_paise', greatest(lim - held - way, 0),
    'balance_paise', bal, 'tier_id', fee ->> 'tier_id',
    'first_done', exists (select 1 from orders.b2b_orders where org_id = shop and kind = 'first' and status <> 'cancelled'));
end $$;

-- Refill prices for a list of SKUs (the cart shows "you pay" before ordering — PRD 17.1).
create or replace function orders.refill_prices(shop uuid, skus uuid[]) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare tier uuid;
begin
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Not allowed'; end if;
  tier := (franchise.fee_state(shop) ->> 'tier_id')::uuid;
  return coalesce((select jsonb_object_agg(s, catalog.refill_price(s, shop, tier)) from unnest(skus) s), '{}'::jsonb);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Place a refill. lines: [{unit_id, boxes, contents: [{sku_id, qty}]}]. pay_method: upi | card | balance.
-- Returns {order, status, pay_paise, payment?}.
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

-- The refill is paid (gateway capture, or from the balance): post `refill_paid` and release the parts to the brands.
create or replace function orders.refill_paid(ord uuid, payment uuid, amount bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare o orders.b2b_orders; brand bigint; share bigint; lines jsonb;
begin
  select * into o from orders.b2b_orders where id = ord for update;
  if o.id is null or o.kind <> 'refill' then raise exception 'Refill not found'; end if;
  if payment is not null and o.payment_id is distinct from payment then raise exception 'Payment is not for this refill'; end if;
  if amount <> o.pay_paise then raise exception 'Payment amount does not match the refill'; end if;
  if o.status = 'awaiting_payment' then
    update orders.b2b_orders set status = 'placed', paid_at = now() where id = ord;
    update orders.sub_orders set status = 'placed' where order_id = ord and status = 'awaiting_payment';
  end if;
  -- core/ledger refillPaid: debit escrow (or the shop's balance); credit the brand cost to stock clearing; QAPDA's share
  -- (refill price − brand rate) credited, or debited when negative (QAPDA funds the gap, decision 0007).
  -- A payment arriving for a refill cancelled meanwhile still posts; the cancellation then posts refill_cancelled.
  select coalesce(sum(qty * brand_rate_paise), 0) into brand from orders.line_skus x join orders.sub_orders s on s.id = x.sub_order_id where s.order_id = ord;
  share := amount - brand;
  lines := jsonb_build_array(
    jsonb_build_object('org_id', case when payment is null then o.org_id end, 'account', case when payment is null then 'franchisee_payable' else 'escrow_cash' end,
                       'side', 'debit', 'paise', amount),
    jsonb_build_object('org_id', o.org_id, 'account', 'stock_clearing', 'side', 'credit', 'paise', brand));
  if share > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'credit', 'paise', share);
  elsif share < 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'debit', 'paise', -share);
  end if;
  perform ledger.post_entry('refill_paid', 'refill:' || ord, now(), ord, 'Refill ' || coalesce(o.pay_method, ''), lines);
  perform identity.audit(o.org_id, 'refill_paid', 'orders.b2b_orders:' || ord, null, jsonb_build_object('pay_paise', amount));
end $$;

-- A paid refill part cancelled before dispatch: the shop's money back to its balance (core/ledger refillCancelled).
create or replace function orders.refill_part_cancelled(sub uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s orders.sub_orders; o orders.b2b_orders; share bigint; lines jsonb;
begin
  select * into s from orders.sub_orders where id = sub;
  select * into o from orders.b2b_orders where id = s.order_id;
  if o.kind <> 'refill' or o.paid_at is null then return; end if;
  share := s.total_pay_paise - s.total_brand_paise;
  lines := jsonb_build_array(
    jsonb_build_object('org_id', o.org_id, 'account', 'stock_clearing', 'side', 'debit', 'paise', s.total_brand_paise),
    jsonb_build_object('org_id', o.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', s.total_pay_paise));
  if share > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'debit', 'paise', share);
  elsif share < 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'credit', 'paise', -share);
  end if;
  perform ledger.post_entry('refill_cancelled', 'refill-cancel:' || sub, now(), o.id, 'Refill part cancelled', lines);
end $$;

-- Replaces 0017: the gateway's confirmation also completes refills.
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
  end if;
end $$;

-- A payment still waiting is closed when what it pays for is cancelled (a late gateway confirmation is then refused).
create or replace function payments.void_if_open(payment uuid, reason text) returns void
language sql security definer set search_path = '' as $$
  update payments.payments set status = 'failed', decided_at = now(), failure_reason = reason where id = payment and status = 'created'
$$;

-- Replaces 0017: a shop's own refill payment can be test-paid too (mock gateway only).
create or replace function payments.test_decide(payment uuid, paid boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  if payments.gateway() ->> 'mode' <> 'mock' then raise exception 'Test payments are switched off'; end if;
  select * into p from payments.payments where id = payment;
  if p.id is null or p.gateway <> 'mock' or not identity.can_act(p.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Payment not found'; end if;
  if paid then perform payments.capture(payment, 'pay_test_' || replace(gen_random_uuid()::text, '-', ''));
  else perform payments.fail(payment, 'Test: payment failed'); end if;
end $$;

-- Replaces 0014: the shop cancels a whole order before any brand packs it — also an unpaid refill (pieces back to the
-- brands) or a paid one (money back to its balance).
create or replace function orders.cancel_my_order(ord uuid, reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare o orders.b2b_orders; s record;
begin
  select * into o from orders.b2b_orders where id = ord for update;
  if o.id is null or not identity.can_act(o.org_id, array['franchisee_owner']) then raise exception 'Order not found'; end if;
  if o.status not in ('placed', 'awaiting_payment') then raise exception 'This order is already %', o.status; end if;
  if exists (select 1 from orders.sub_orders where order_id = ord and status not in ('placed', 'awaiting_payment', 'cancelled')) then
    raise exception 'A brand has started packing — ask QAPDA to cancel';
  end if;
  if o.payment_id is not null then perform payments.void_if_open(o.payment_id, 'Order cancelled by the shop'); end if;
  for s in select id, status from orders.sub_orders where order_id = ord and status <> 'cancelled' for update loop
    perform orders.release_stock(s.id);
    update orders.sub_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = s.id;
    perform orders.refill_part_cancelled(s.id);
  end loop;
  update orders.b2b_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = ord;
  perform identity.audit(o.org_id, 'order_cancelled', 'orders.b2b_orders:' || ord, null, jsonb_build_object('by', 'shop', 'reason', reason));
end $$;

-- Replaces 0015: QAPDA cancels one brand's part before dispatch — a paid refill part's money goes back to the shop.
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
  perform orders.refill_part_cancelled(sub);
  if not exists (select 1 from orders.sub_orders where order_id = s.order_id and status <> 'cancelled') then
    update orders.b2b_orders set status = 'cancelled', cancelled_by = auth.uid(), cancelled_at = now(), cancel_reason = reason where id = s.order_id;
  end if;
  perform identity.audit(s.org_id, 'sub_order_cancelled', 'orders.sub_orders:' || sub, jsonb_build_object('status', s.status),
    jsonb_build_object('by', 'qapda', 'reason', reason));
end $$;

revoke execute on function orders.on_the_way_mrp(uuid), inventory.received_mrp(text[]), orders.refill_room(uuid), orders.refill_prices(uuid, uuid[]),
  orders.place_refill(uuid, jsonb, text), orders.refill_paid(uuid, uuid, bigint), orders.refill_part_cancelled(uuid), payments.void_if_open(uuid, text) from public;
grant execute on function orders.refill_room(uuid), orders.refill_prices(uuid, uuid[]), orders.place_refill(uuid, jsonb, text) to authenticated;
grant execute on all functions in schema orders, inventory, payments to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('orders.refill', null, false, 'Store OS: refill — any product within the free limit, paid by UPI / card (gateway) or balance');
