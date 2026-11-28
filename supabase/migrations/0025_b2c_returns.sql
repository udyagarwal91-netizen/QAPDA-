-- 0025 Customer returns and online GST invoices (PRD 13.2, 16.5, 19.3, 20.2–20.4; decision 0020). Additive.
-- MONEY CODE: refunds post `reversal` (customer refund from the money held), reverse pickup by a QAPDA rider posts
-- `reverse_freight` (debited to the shop, PRD 20.2), and the replaced settlement posts `online_sale` on what the customer
-- kept. Needs a separate fresh review before merge (CLAUDE.md rule 8).
--
-- Try and Buy (products marked try_and_buy): at the door the customer can hand pieces back; they are refunded at once and
-- go back to the shop's stock. Standard return: within 12 hours of delivery the customer asks (reason); QAPDA approves or
-- rejects; the original deliverer (the shop's boy or a QAPDA rider) collects it, scanning the pieces; the shop scans them
-- back into stock; then the customer is refunded. Non-returnable products (hygiene) cannot be returned.
-- At delivery the shop's GST invoice is issued (the shop is the seller in B2C, PRD 19.3); returns get credit notes.

-- ---------------------------------------------------------------------------------------------------------
alter table b2c.orders add column returned_paise bigint not null default 0;      -- refunded to the customer (items)
alter table b2c.orders add column invoice_no text;
alter table b2c.orders add column seller jsonb;
alter table b2c.orders drop constraint orders_status_check;
alter table b2c.orders add constraint orders_status_check check (status in
  ('awaiting_payment', 'placed', 'accepted', 'packed', 'ready_for_pickup', 'out_for_delivery', 'delivered', 'completed', 'cancelled', 'returned'));
alter table b2c.order_lines add column hsn text;
alter table b2c.order_lines add column gst_bps integer;
alter table b2c.order_lines add column taxable_paise bigint;
alter table b2c.order_lines add column cgst_paise bigint;
alter table b2c.order_lines add column sgst_paise bigint;
alter table b2c.order_lines add column returned text check (returned in ('at_door', 'after_delivery'));

create table b2c.returns (
  id               uuid primary key default gen_random_uuid(),
  order_id         uuid not null references b2c.orders(id),
  shop_id          uuid not null references identity.organisations(id),
  customer_id      uuid not null,
  line_ids         uuid[] not null,
  reason           text not null,
  status           text not null default 'requested' check (status in ('requested', 'approved', 'rejected', 'picked_up', 'received')),
  pickup_by        text check (pickup_by in ('own', 'qapda')),
  rider_org        uuid references identity.organisations(id),
  refund_paise     bigint not null,
  cost_paise       bigint not null default 0,
  credit_note_no   text,
  note             text,
  created_at       timestamptz not null default now(),
  decided_by uuid, decided_at timestamptz, picked_at timestamptz, received_at timestamptz
);
create index b2c_returns_order on b2c.returns (order_id);
alter table b2c.returns enable row level security;
create policy b2c_returns_visible on b2c.returns for select to authenticated
  using (customer_id = auth.uid() or identity.is_qapda_staff() or shop_id = any (identity.my_org_ids()) or rider_org = any (identity.my_org_ids()));
grant select on b2c.returns to authenticated;
grant all on b2c.returns to service_role;

-- Catalog: can this SKU be returned / tried at the door (product flags; PRD 13.2).
create or replace function catalog.sku_return_rules(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('returnable', p.returnable, 'try_and_buy', p.try_and_buy)
    from catalog.skus k join catalog.products p on p.id = k.product_id where k.id = sku
$$;
revoke execute on function catalog.sku_return_rules(uuid) from public;
grant execute on function catalog.sku_return_rules(uuid) to service_role;

-- Refund the customer for these lines from the money held (gateway refund plugs in here). Internal.
create or replace function b2c.refund_lines(ord uuid, lines uuid[], why text, key text) returns bigint
language plpgsql security definer set search_path = '' as $$
declare amt bigint;
begin
  select coalesce(sum(price_paise), 0) into amt from b2c.order_lines where order_id = ord and id = any (lines);
  if amt > 0 then
    perform ledger.post_entry('reversal', key, now(), null, why, jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', amt),
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', amt)));
    update b2c.orders set returned_paise = returned_paise + amt where id = ord;
  end if;
  return amt;
end $$;

-- Delivered (replaces 0023): code at the door; Try and Buy pieces handed back are refunded at once; GST invoice issued.
drop function b2c.deliver(uuid, text);
create or replace function b2c.deliver(ord uuid, code text, door_returns uuid[] default '{}') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; back uuid[] := coalesce(door_returns, '{}'); bad uuid; l record; info jsonb; g jsonb; sel jsonb; refund bigint := 0; inv text;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not (identity.can_act(o.shop_id, array['franchisee_owner', 'cashier', 'delivery_boy']) and o.delivery_by = 'own'
                          or o.rider_org is not null and identity.can_act(o.rider_org, array['rider'])) then raise exception 'Order not found'; end if;
  if o.status <> 'out_for_delivery' then raise exception 'This order is %', o.status; end if;
  if trim(coalesce(code, '')) <> o.otp then raise exception 'Wrong code — ask the customer for the 4-digit code in their app'; end if;
  select x into bad from unnest(back) x where not exists (select 1 from b2c.order_lines where id = x and order_id = ord)
     or not (catalog.sku_return_rules((select sku_id from b2c.order_lines where id = x)) ->> 'try_and_buy')::boolean limit 1;
  if bad is not null then raise exception 'Only Try and Buy items of this order can be handed back at the door'; end if;
  if cardinality(back) > 0 then
    perform inventory.unsell(o.shop_id, array(select piece_serial from b2c.order_lines where id = any (back)));
    update b2c.order_lines set returned = 'at_door' where id = any (back);
    refund := b2c.refund_lines(ord, back, 'Try and Buy: returned at the door', 'b2c-door:' || ord);
  end if;
  -- GST invoice for what the customer kept, in the shop's name (one series with the shop's POS bills).
  if exists (select 1 from b2c.order_lines where order_id = ord and returned is null) then
    select jsonb_build_object('name', coalesce(k.details ->> 'legal_name', so.name), 'trade_name', so.name, 'gstin', k.details ->> 'gstin',
                              'address', k.details ->> 'address', 'state_code', left(k.details ->> 'gstin', 2)) into sel
      from identity.organisations so left join lateral (select details from identity.kyc_applications where org_id = so.id and status = 'approved' order by decided_at desc limit 1) k on true
     where so.id = o.shop_id;
    for l in select * from b2c.order_lines where order_id = ord and returned is null loop
      info := catalog.sku_sale_info(l.sku_id);
      g := pos.gst_split(l.price_paise, (info ->> 'gst_bps')::int);
      update b2c.order_lines set hsn = info ->> 'hsn', gst_bps = (info ->> 'gst_bps')::int, taxable_paise = (g ->> 'taxable')::bigint,
        cgst_paise = (g ->> 'cgst')::bigint, sgst_paise = (g ->> 'sgst')::bigint where id = l.id;
    end loop;
    inv := pos.next_number(o.shop_id, 'INV');
  end if;
  update b2c.orders set status = case when inv is null then 'returned' else 'delivered' end, delivered_at = now(), invoice_no = inv, seller = sel where id = ord;
  return jsonb_build_object('invoice_no', inv, 'refund_paise', refund, 'returned_at_door', cardinality(back));
end $$;

-- The customer asks to return items within 12 hours of delivery (non-returnable products refused).
create or replace function b2c.request_return(ord uuid, lines uuid[], reason text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; rid uuid; t jsonb := b2c.terms(); ls uuid[] := array(select distinct x from unnest(coalesce(lines, '{}')) x);
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.customer_id <> auth.uid() then raise exception 'Order not found'; end if;
  if o.status <> 'delivered' then raise exception 'Only a delivered order can be returned'; end if;
  if now() > o.delivered_at + make_interval(hours => (t ->> 'return_hours')::int) then raise exception 'The % hour return window has closed', t ->> 'return_hours'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Tell us why you are returning it'; end if;
  if cardinality(ls) = 0 then raise exception 'Choose the items to return'; end if;
  if (select count(*) from b2c.order_lines where order_id = ord and id = any (ls) and returned is null) <> cardinality(ls) then raise exception 'An item is not on this order or already returned'; end if;
  if exists (select 1 from b2c.order_lines where id = any (ls) and not (catalog.sku_return_rules(sku_id) ->> 'returnable')::boolean) then
    raise exception 'Some of these items cannot be returned (hygiene policy)';
  end if;
  if exists (select 1 from b2c.returns where order_id = ord and status in ('requested', 'approved', 'picked_up') and line_ids && ls) then raise exception 'A return for these items is already open'; end if;
  insert into b2c.returns (order_id, shop_id, customer_id, line_ids, reason, refund_paise, pickup_by)
    values (ord, o.shop_id, o.customer_id, ls, trim(reason), (select sum(price_paise) from b2c.order_lines where id = any (ls)), o.delivery_by) returning id into rid;
  return rid;
end $$;

-- QAPDA approves or rejects (PRD 13.2: admin reviews).
create or replace function b2c.decide_return(ret uuid, approve boolean, reason_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare r b2c.returns;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff decide returns'; end if;
  select * into r from b2c.returns where id = ret for update;
  if r.id is null or r.status <> 'requested' then raise exception 'Return not open'; end if;
  if not approve and coalesce(trim(reason_text), '') = '' then raise exception 'Give the customer a reason'; end if;
  update b2c.returns set status = case when approve then 'approved' else 'rejected' end, note = nullif(trim(reason_text), ''), decided_by = auth.uid(), decided_at = now() where id = ret;
end $$;

-- Reverse pickup jobs for riders (approved returns whose order a QAPDA rider delivered).
create or replace function b2c.rider_return_jobs(rider uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not identity.can_act(rider, array['rider']) then raise exception 'Only QAPDA riders'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('return', r.id, 'address', o.address, 'items', cardinality(r.line_ids), 'shop', so.name,
                    'earning_paise', (b2c.terms() ->> 'rider_paise')::bigint, 'mine', r.rider_org = rider) order by r.decided_at)
                    from b2c.returns r join b2c.orders o on o.id = r.order_id join identity.organisations so on so.id = r.shop_id
                   where r.pickup_by = 'qapda' and (r.status = 'approved' and r.rider_org is null or r.rider_org = rider and r.status in ('approved', 'picked_up'))), '[]'::jsonb);
end $$;

-- Collect from the customer: the pieces scanned must be the returned items. Own boy or the QAPDA rider (who takes the job).
create or replace function b2c.return_pickup(ret uuid, rider uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare r b2c.returns; ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(serials, '{}')) x);
begin
  select * into r from b2c.returns where id = ret for update;
  if r.id is null or r.status <> 'approved' then raise exception 'Return not ready for pickup'; end if;
  if r.pickup_by = 'qapda' then
    if rider is null or not identity.can_act(rider, array['rider']) then raise exception 'A QAPDA rider collects this return'; end if;
    if r.rider_org is not null and r.rider_org <> rider then raise exception 'Another rider took this return'; end if;
  elsif not identity.can_act(r.shop_id, array['franchisee_owner', 'cashier', 'delivery_boy']) then raise exception 'Return not found';
  end if;
  if (select string_agg(piece_serial, ',' order by piece_serial) from b2c.order_lines where id = any (r.line_ids))
     <> (select string_agg(y, ',' order by y) from unnest(ps) y) then raise exception 'These are not the pieces being returned — check the stickers'; end if;
  update b2c.returns set status = 'picked_up', picked_at = now(), rider_org = case when r.pickup_by = 'qapda' then rider end where id = ret;
end $$;

-- The shop scans the pieces back into stock: the customer is refunded; a QAPDA rider's pickup is charged to the shop.
create or replace function b2c.return_received(ret uuid, serials text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r b2c.returns; ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(serials, '{}')) x);
        amt bigint; cost bigint := 0; cn text;
begin
  select * into r from b2c.returns where id = ret for update;
  if r.id is null or not identity.can_act(r.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Return not found'; end if;
  if r.status <> 'picked_up' then raise exception 'This return is %', r.status; end if;
  if (select string_agg(piece_serial, ',' order by piece_serial) from b2c.order_lines where id = any (r.line_ids))
     <> (select string_agg(y, ',' order by y) from unnest(ps) y) then raise exception 'Scan exactly the returned pieces'; end if;
  perform inventory.unsell(r.shop_id, ps);
  update b2c.order_lines set returned = 'after_delivery' where id = any (r.line_ids);
  amt := b2c.refund_lines(r.order_id, r.line_ids, 'Customer return — refund', 'b2c-return:' || ret);
  if r.pickup_by = 'qapda' then
    cost := (b2c.terms() ->> 'rider_paise')::bigint;
    if cost > 0 then   -- core/ledger reverseFreight (B2C reverse pickup), paid to the rider
      perform ledger.post_entry('reverse_freight', 'b2c-return-pickup:' || ret, now(), null, 'Reverse pickup', jsonb_build_array(
        jsonb_build_object('org_id', r.shop_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', cost),
        jsonb_build_object('org_id', r.rider_org, 'account', 'rider_payable', 'side', 'credit', 'paise', cost)));
    end if;
  end if;
  if (select invoice_no from b2c.orders where id = r.order_id) is not null then cn := pos.next_number(r.shop_id, 'CN'); end if;
  update b2c.returns set status = 'received', received_at = now(), cost_paise = cost, credit_note_no = cn where id = ret;
  if not exists (select 1 from b2c.order_lines where order_id = r.order_id and returned is null) then
    update b2c.orders set status = 'returned' where id = r.order_id and status = 'delivered';
  end if;
  return jsonb_build_object('refund_paise', amt, 'pickup_cost_paise', cost, 'credit_note_no', cn);
end $$;

-- Settlement (replaces 0023): wait while a return is open; online_sale on what was kept (QAPDA cut on kept items; the
-- gateway fee on the whole payment stays with the shop); delivery fee as before.
create or replace function b2c.settle_due(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; t jsonb := b2c.terms(); kept bigint; cut bigint; fee bigint; rider bigint; n int := 0; lines jsonb; shop bigint;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can settle online orders'; end if;
  for o in select * from b2c.orders x where x.status in ('delivered', 'returned') and x.completed_at is null
             and x.delivered_at <= at - make_interval(hours => (t ->> 'return_hours')::int)
             and not exists (select 1 from b2c.returns r where r.order_id = x.id and r.status in ('requested', 'approved', 'picked_up')) for update loop
    kept := o.items_paise - o.returned_paise;
    cut := (kept * (t ->> 'online_cut_bps')::bigint + 5000) / 10000;
    fee := coalesce(o.gateway_fee_paise, 0);
    shop := kept - cut - fee;
    lines := jsonb_build_array();
    if kept > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', kept); end if;
    if cut > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut); end if;
    if fee > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'gateway_fees', 'side', 'credit', 'paise', fee); end if;
    if shop > 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', shop);
    elsif shop < 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', -shop);
    end if;
    if jsonb_array_length(lines) >= 2 then perform ledger.post_entry('online_sale', 'b2c-sale:' || o.id, at, null, 'Online sale', lines); end if;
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

-- B2C returns waiting for QAPDA (Admin).
revoke execute on function b2c.refund_lines(uuid, uuid[], text, text), b2c.deliver(uuid, text, uuid[]), b2c.request_return(uuid, uuid[], text),
  b2c.decide_return(uuid, boolean, text), b2c.rider_return_jobs(uuid), b2c.return_pickup(uuid, uuid, text[]), b2c.return_received(uuid, text[]),
  b2c.settle_due(timestamptz) from public;
grant execute on function b2c.deliver(uuid, text, uuid[]), b2c.request_return(uuid, uuid[], text), b2c.decide_return(uuid, boolean, text),
  b2c.rider_return_jobs(uuid), b2c.return_pickup(uuid, uuid, text[]), b2c.return_received(uuid, text[]), b2c.settle_due(timestamptz) to authenticated;
grant execute on all functions in schema b2c to service_role;
