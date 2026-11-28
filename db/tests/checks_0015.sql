-- Checks for migration 0015: stickers, packing station (exact box contents), dispatch, unpack on cancel.
-- Builds on checks_0014: brand A product CLN-BXT (SP box: White S1 M2 L1), franchisee F with limit ₹20,000.
update config.feature_switches set enabled = true where key in ('inventory.qr_stickers', 'inventory.box_labels') and org_id is null;
create temp table if not exists ids as select
  (select id from catalog.selling_units where code = 'CLN-BXT-SP') sp,
  (select id from catalog.skus where code = 'CLN-BXT-WHT-S') ws, (select id from catalog.skus where code = 'CLN-BXT-WHT-M') wm,
  (select id from catalog.skus where code = 'CLN-BXT-WHT-L') wl;
grant select on ids to authenticated;
-- Valid serials (Luhn mod 32, checked against core/inventory-qr in the unit tests).
create temp table ser (n int, s text);
insert into ser values (1,'2222222222'),(2,'333333333L'),(3,'4444444446'),(4,'555555555Q'),(5,'666666666A'),(6,'777777777U'),(7,'888888888E');
grant select on ser to authenticated;

do $$ begin
  assert inventory.serial_valid('2222222222') and not inventory.serial_valid('2222222223'), 'check character';
  assert not inventory.serial_valid('22222222O2'), 'no O in serials';
  raise notice 'ok: serial check character matches the app';
end $$;

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
-- F places a first order of 16 SP White boxes (₹19,200).
do $$ declare o uuid; begin
  o := orders.place_first_order('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('unit_id', (select sp from ids), 'boxes', 16,
      'contents', (select jsonb_build_array(jsonb_build_object('sku_id', ws, 'qty', 1), jsonb_build_object('sku_id', wm, 'qty', 2), jsonb_build_object('sku_id', wl, 'qty', 1)) from ids))));
  perform set_config('qapda.o15', o::text, false);
end $$;

-- Brand A packing prints stickers.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
do $$ begin
  begin perform inventory.issue_pieces((select ws from ids), array['2222222223']); raise exception 'FAIL: bad serial issued';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform inventory.issue_pieces((select ws from ids), array['2222222222']);
  perform inventory.issue_pieces((select wm from ids), array['333333333L', '4444444446', '555555555Q']);
  perform inventory.issue_pieces((select wl from ids), array['666666666A']);
  begin perform inventory.issue_pieces((select wl from ids), array['666666666A']); raise exception 'FAIL: serial reused';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from inventory.pieces where status = 'printed' and serial in (select s from ser)) = 5, 'five printed pieces';
  raise notice 'ok: stickers issue valid, never-reused serials for approved SKUs';
end $$;

-- Packing: the box must match the line exactly.
do $$ declare sub uuid; line uuid; begin
  select id into sub from orders.sub_orders where order_id = current_setting('qapda.o15')::uuid;
  select id into line from orders.order_lines where sub_order_id = sub;
  begin perform orders.seal_box(sub, line, '777777777U', array['2222222222','333333333L','4444444446','666666666A']); raise exception 'FAIL: sealed before packing started';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform orders.start_packing(sub);
  begin perform orders.seal_box(sub, line, '777777777U', array['2222222222','333333333L','666666666A']); raise exception 'FAIL: short box sealed';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform orders.seal_box(sub, line, '777777777U', array['2222222222','333333333L','4444444446','555555555Q','666666666A']); raise exception 'FAIL: over box sealed';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform orders.seal_box(sub, line, '777777777U', array['2222222222','333333333L','333333333L','666666666A']); raise exception 'FAIL: duplicate scan sealed';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert orders.seal_box(sub, line, '777777777U', array['2222222222','333333333L','4444444446','666666666A']) = 1, 'box 1 sealed';
  assert (select status from inventory.boxes where serial = '777777777U') = 'sealed', 'box sealed';
  assert (select box_count from inventory.boxes where serial = '777777777U') = 16, 'box 1 of 16';
  assert (select count(*) from inventory.pieces where box_serial = '777777777U' and status = 'packed') = 4, 'pieces packed';
  begin perform orders.dispatch_sub_order(sub); raise exception 'FAIL: dispatched with 15 boxes missing';
  exception when raise_exception then
    if sqlerrm like 'FAIL:%' then raise; end if;
    assert sqlerrm like '15 box(es) still to pack', sqlerrm;
  end;
  begin perform inventory.void_piece('2222222222', 'torn'); raise exception 'FAIL: packed piece voided';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform inventory.void_piece('555555555Q', 'torn sticker');
  perform set_config('qapda.sub15', sub::text, false);
  raise notice 'ok: a box seals only with exactly the ordered pieces; dispatch waits for every box; damaged stickers are voided';
end $$;

-- Another brand cannot pack these pieces; the shop sees the box coming.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  begin perform orders.seal_box(current_setting('qapda.sub15')::uuid, (select id from orders.order_lines limit 1), '888888888E', array['2222222222']); raise exception 'FAIL: brand B packed';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from inventory.pieces where serial in (select s from ser)) = 0, 'brand B sees no pieces of brand A';
  raise notice 'ok: other brands cannot see or pack these pieces';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from inventory.boxes where serial = '777777777U') = 1, 'shop sees the box addressed to it';
  raise notice 'ok: the shop sees the sealed box addressed to it';
end $$;

-- QAPDA cancels the part being packed: the box is emptied and its pieces can be packed again.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform orders.cancel_sub_order(current_setting('qapda.sub15')::uuid, 'Test: cancel while packing');
  assert (select status from inventory.boxes where serial = '777777777U') = 'emptied', 'box emptied';
  assert (select count(*) from inventory.pieces where serial in ('2222222222','333333333L','4444444446','666666666A') and status = 'printed' and box_serial is null) = 4, 'pieces back to printed';
  raise notice 'ok: cancelling a part being packed empties its boxes and frees the pieces';
end $$;
reset role;

-- Full dispatch path on a small order (direct set-up as the database owner: a 1-box order line).
do $$ declare sub uuid; line uuid; begin
  insert into orders.b2b_orders (id, org_id, kind, total_mrp_paise, limit_paise, placed_by)
    values ('90000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000000f', 'first', 120000, 2000000, gen_random_uuid());
  insert into orders.sub_orders (id, order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces)
    values ('90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000f', 'packing', 120000, 48000, 4);
  insert into orders.order_lines (id, sub_order_id, org_id, unit_id, unit_code, product_id, product_name, boxes, pieces_per_box, contents, box_mrp_paise, line_mrp_paise)
    select '90000000-0000-0000-0000-000000000003', '90000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-00000000000a', sp,
      'CLN-BXT-SP', (select product_id from catalog.selling_units where id = sp), 'Colin Box Test', 1, 4,
      jsonb_build_array(jsonb_build_object('sku_id', ws, 'qty', 1), jsonb_build_object('sku_id', wm, 'qty', 2), jsonb_build_object('sku_id', wl, 'qty', 1)), 120000, 120000 from ids;
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
do $$ begin
  perform orders.seal_box('90000000-0000-0000-0000-000000000002', '90000000-0000-0000-0000-000000000003', '888888888E', array['2222222222','333333333L','4444444446','666666666A']);
  perform orders.dispatch_sub_order('90000000-0000-0000-0000-000000000002');
  assert (select status from orders.sub_orders where id = '90000000-0000-0000-0000-000000000002') = 'dispatched', 'part dispatched';
  assert (select status from inventory.boxes where serial = '888888888E') = 'dispatched', 'box dispatched';
  assert (select count(*) from inventory.pieces where box_serial = '888888888E' and status = 'dispatched') = 4, 'pieces dispatched';
  assert (select count(*) from inventory.scan_events where box_serial = '888888888E' and action in ('pack', 'seal', 'dispatch')) = 6, 'scans logged: 4 pack, seal, dispatch';
  raise notice 'ok: with every box sealed the part is dispatched; every scan is logged';
end $$;
reset role;
