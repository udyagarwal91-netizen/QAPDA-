-- Checks for migration 0014: first B2B order (95%–105% of limit), box rules, stock held, cancellation, walls.
-- Uses checks_0012's live product CLN-BXT (brand A) and checks_0013's franchisee F (fee ₹10,000 confirmed → limit ₹20,000).
-- CLN-BXT stock: White S10 M20 L5 (MRP ₹330 for M after 0012's change → re-approved below), Black S4 M8 L0.
update config.feature_switches set enabled = true where key = 'orders.b2b_cart' and org_id is null;
update catalog.skus set mrp_status = 'approved', mrp_paise = 30000 where code = 'CLN-BXT-WHT-M';
update catalog.skus set stock = 200 where code like 'CLN-BXT-%';
update catalog.products set status = 'live' where base_code = 'CLN-BXT';
create temp table ids as select
  (select id from catalog.selling_units where code = 'CLN-BXT-SP') sp, (select id from catalog.selling_units where code = 'CLN-BXT-SO') so,
  (select id from catalog.selling_units where code = 'CLN-BXT-BP') bp, (select id from catalog.selling_units where code = 'CLN-BXT-AL') al,
  (select id from catalog.skus where code = 'CLN-BXT-WHT-S') ws, (select id from catalog.skus where code = 'CLN-BXT-WHT-M') wm,
  (select id from catalog.skus where code = 'CLN-BXT-WHT-L') wl, (select id from catalog.skus where code = 'CLN-BXT-BLK-S') bs,
  (select id from catalog.skus where code = 'CLN-BXT-BLK-M') bm;
grant select on ids to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);

-- Box rules (PRD 15.3).
do $$ declare i ids; begin
  select * into i from ids;
  -- Solid pack SP: one colour, ratio S1 M2 L1.
  assert catalog.box_problem(i.sp, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 2), jsonb_build_object('sku_id', i.wl, 'qty', 1))) is null, 'SP correct';
  assert catalog.box_problem(i.sp, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 1), jsonb_build_object('sku_id', i.wl, 'qty', 1))) like 'Sizes must follow%', 'SP wrong ratio';
  assert catalog.box_problem(i.sp, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.bm, 'qty', 2), jsonb_build_object('sku_id', i.wl, 'qty', 1))) = 'Choose exactly one colour for this box', 'SP two colours';
  -- Buyer splits 6 per colour (SO).
  assert catalog.box_problem(i.so, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 4), jsonb_build_object('sku_id', i.wl, 'qty', 2))) is null, 'SO split 4+2';
  assert catalog.box_problem(i.so, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 5))) like 'Allocate exactly 6%', 'SO short';
  -- Buyer picks 2+ colours, ratio S1 M1 (BP).
  assert catalog.box_problem(i.bp, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 1))) like 'Choose at least 2 colours', 'BP one colour';
  assert catalog.box_problem(i.bp, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 1), jsonb_build_object('sku_id', i.bs, 'qty', 1), jsonb_build_object('sku_id', i.bm, 'qty', 1))) is null, 'BP two colours';
  -- Assorted loose AL: White only, exactly 12 pieces any sizes.
  assert catalog.box_problem(i.al, jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 6), jsonb_build_object('sku_id', i.wm, 'qty', 6))) is null, 'AL 12';
  assert catalog.box_problem(i.al, jsonb_build_array(jsonb_build_object('sku_id', i.bs, 'qty', 12))) like 'This box holds only%', 'AL wrong colour';
  raise notice 'ok: box contents are checked against each box type''s rules';
end $$;

-- First order: SP box = ₹1,200 at MRP (4 × ₹300). Limit ₹20,000 → 95% = ₹19,000, 105% = ₹21,000.
do $$ declare i ids; o uuid; begin
  select * into i from ids;
  begin
    perform orders.place_first_order('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('unit_id', i.sp, 'boxes', 15,
      'contents', jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 2), jsonb_build_object('sku_id', i.wl, 'qty', 1)))));
    raise exception 'FAIL: ₹18,000 first order accepted';
  exception when raise_exception then
    if sqlerrm like 'FAIL:%' then raise; end if;
    assert sqlerrm like '%at least 95%% of your limit: add goods worth ₹1,000 more%', 'tells how much more: ' || sqlerrm;
  end;
  begin
    perform orders.place_first_order('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('unit_id', i.sp, 'boxes', 18,
      'contents', jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 2), jsonb_build_object('sku_id', i.wl, 'qty', 1)))));
    raise exception 'FAIL: ₹21,600 first order accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select stock from catalog.skus where code = 'CLN-BXT-WHT-M') = 200, 'refused orders hold no stock';
  -- ₹20,400 = 17 boxes → between 95% and 105%.
  o := orders.place_first_order('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('unit_id', i.sp, 'boxes', 17,
      'contents', jsonb_build_array(jsonb_build_object('sku_id', i.ws, 'qty', 1), jsonb_build_object('sku_id', i.wm, 'qty', 2), jsonb_build_object('sku_id', i.wl, 'qty', 1)))));
  assert (select total_mrp_paise from orders.b2b_orders where id = o) = 2040000, 'order ₹20,400 at MRP';
  assert (select stock from catalog.skus where code = 'CLN-BXT-WHT-M') = 166, 'stock held at once (200 − 34)';
  assert (select string_agg(sku_code || ':' || qty || ':' || mrp_paise || ':' || brand_rate_paise, ' ' order by sku_code) from orders.line_skus) =
         'CLN-BXT-WHT-L:17:30000:12000 CLN-BXT-WHT-M:34:30000:12000 CLN-BXT-WHT-S:17:30000:12000', 'MRP and brand rate locked per SKU';
  assert (select pieces || ':' || total_brand_paise from orders.sub_orders where order_id = o) = '68:816000', 'brand part: 68 pieces, ₹8,160 at brand rate';
  begin
    perform orders.place_first_order('10000000-0000-0000-0000-00000000000f', '[]'); raise exception 'FAIL: second first order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform set_config('qapda.order', o::text, false);
  raise notice 'ok: first order must be 95%%–105%% of the limit; stock held at once; prices locked';
end $$;

-- Overselling: an order bigger than stock is refused with the SKU named.
reset role;
update catalog.skus set stock = 3 where code = 'CLN-BXT-BLK-S';
set role authenticated;
do $$ begin
  begin
    perform orders.cancel_my_order(current_setting('qapda.order')::uuid, 'test');  -- frees the shop to try again
  end;
  begin
    perform orders.place_first_order('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('unit_id', (select bp from ids), 'boxes', 17,
      'contents', (select jsonb_build_array(jsonb_build_object('sku_id', ws, 'qty', 1), jsonb_build_object('sku_id', wm, 'qty', 1), jsonb_build_object('sku_id', bs, 'qty', 1), jsonb_build_object('sku_id', bm, 'qty', 1)) from ids))));
    raise exception 'FAIL: oversold';
  exception when raise_exception then
    if sqlerrm like 'FAIL:%' then raise; end if;
    assert sqlerrm like 'Only 3 pieces of CLN-BXT-BLK-S are left%', 'names the SKU: ' || sqlerrm;
  end;
  assert (select stock from catalog.skus where code = 'CLN-BXT-WHT-M') = 200, 'shop cancel returned the stock';
  assert (select status from orders.b2b_orders where id = current_setting('qapda.order')::uuid) = 'cancelled', 'cancelled';
  raise notice 'ok: never oversells; shop cancels its whole order and stock comes back';
end $$;

-- Place again; brand starts packing; shop can no longer cancel; QAPDA can.
do $$ declare o uuid; begin
  o := orders.place_first_order('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('unit_id', (select sp from ids), 'boxes', 16,
      'contents', (select jsonb_build_array(jsonb_build_object('sku_id', ws, 'qty', 1), jsonb_build_object('sku_id', wm, 'qty', 2), jsonb_build_object('sku_id', wl, 'qty', 1)) from ids))));
  perform set_config('qapda.order', o::text, false);
end $$;
-- Brand B sees nothing of it; brand A sees its part and ships to the shop.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  assert (select count(*) from orders.sub_orders) = 0 and (select count(*) from orders.line_skus) = 0, 'brand B sees nothing';
  assert orders.ship_to((select id from orders.sub_orders limit 1)) is null, 'brand B gets no address';
  raise notice 'ok: other brands see nothing of the order';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);  -- brand A packing
do $$ declare s uuid; begin
  select id into s from orders.sub_orders where status = 'placed';
  assert s is not null, 'brand A packing sees its part';
  assert (select count(*) from orders.b2b_orders) = 0, 'brand does not see the shop''s whole order';
  assert (orders.ship_to(s) ->> 'name') = 'Franchisee F', 'brand sees where to ship';
  perform orders.start_packing(s);
  raise notice 'ok: brand sees its part, the ship-to address, and starts packing';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform orders.cancel_my_order(current_setting('qapda.order')::uuid, 'changed mind'); raise exception 'FAIL: shop cancelled after packing started';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform orders.cancel_sub_order((select id from orders.sub_orders where order_id = current_setting('qapda.order')::uuid), 'x'); raise exception 'FAIL: shop used staff cancel';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: once packing starts only QAPDA can cancel';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform orders.cancel_sub_order((select id from orders.sub_orders where order_id = current_setting('qapda.order')::uuid), 'Brand cannot fill — shop agreed');
  assert (select status from orders.b2b_orders where id = current_setting('qapda.order')::uuid) = 'cancelled', 'whole order cancelled when its only part is';
  assert (select stock from catalog.skus where code = 'CLN-BXT-WHT-M') = 200, 'stock returned to the brand';
  raise notice 'ok: QAPDA cancels a brand''s part with a reason; stock goes back';
end $$;
-- Apps cannot take or return stock directly.
do $$ begin
  begin perform catalog.take_stock((select wm from ids), 1); raise exception 'FAIL: app took stock directly';
  exception when insufficient_privilege then null; end;
  begin insert into orders.b2b_orders (org_id, kind, total_mrp_paise, limit_paise, placed_by) values ('10000000-0000-0000-0000-00000000000f', 'first', 1, 1, gen_random_uuid());
    raise exception 'FAIL: app wrote an order directly';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: stock and orders change only through the order functions';
end $$;
reset role;
do $$ begin
  assert (select count(*) from audit.events where action in ('order_placed', 'order_cancelled', 'packing_started', 'sub_order_cancelled')) = 5, 'order actions audited';
  raise notice 'ok: every order action is in the audit log';
end $$;
