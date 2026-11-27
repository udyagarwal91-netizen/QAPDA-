-- Checks for migration 0047 (review of 0045, finding H1): replacement goods that left-over refill money pays are not
-- reserved again from the fee, so an exit refund is not cut.
reset role;
select set_config('request.jwt.claim.sub', '', false);
-- order of `n` pieces of one SKU (one line, one SKU), status given; returns sub_order id
create or replace function pg_temp.mk_order(shop uuid, kind text, sub_status text, n int) returns uuid language plpgsql as $$
declare o uuid; s uuid; l uuid; k catalog.skus; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M';
  insert into orders.b2b_orders (org_id, kind, status, total_mrp_paise, limit_paise, placed_by) values (shop, kind, 'placed', n*k.mrp_paise, 0, '00000000-0000-0000-0000-0000000000c1') returning id into o;
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces) values (o, k.org_id, shop, sub_status, n*k.mrp_paise, n*k.brand_rate_paise, n) returning id into s;
  insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, product_id, product_name, boxes, pieces_per_box, contents, box_mrp_paise, line_mrp_paise)
    select s, k.org_id, u.id, u.code, u.product_id, 'G', n, 1, '[]', k.mrp_paise, n*k.mrp_paise from catalog.selling_units u where u.code = 'CLN-BXT-SP';
  insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise, refill_price_paise)
    select (select id from orders.order_lines where sub_order_id = s), s, k.org_id, k.id, k.code, n, k.mrp_paise, k.brand_rate_paise, case when kind = 'refill' then k.mrp_paise * 60 / 100 else 0 end;
  return s;
end $$;
-- pack one piece into a new box of that sub-order (sealed, piece 'packed')
create or replace function pg_temp.pack(sub uuid, box text, serial text) returns void language plpgsql as $$
declare k catalog.skus; s orders.sub_orders; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M'; select * into s from orders.sub_orders where id = sub;
  insert into inventory.boxes (serial, org_id, kind, status, box_no, box_count, addressed_to) values (box, k.org_id, 'dispatch', 'sealed', 1, 1, s.franchisee_id);
  insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by) values (box, sub, (select id from orders.order_lines where sub_order_id = sub), k.org_id, 1, array[serial], '00000000-0000-0000-0000-0000000000c1');
  insert into inventory.pieces (serial, org_id, sku_id, status, box_serial) values (serial, k.org_id, k.id, 'packed', box);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at) values (serial, box, k.org_id, '00000000-0000-0000-0000-0000000000c1', 'pack', 'accepted', 't', now());
end $$;
create or replace function pg_temp.fee(shop uuid, paise bigint, key text) returns void language sql as $$
  select ledger.post_entry('franchisee_fee_paid', key, now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', paise),
    jsonb_build_object('org_id', shop, 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', paise)));
$$;
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000c701', 'franchisee', 'Shop H1 (0047)', 'approved');
do $$ declare shop uuid := '10000000-0000-0000-0000-00000000c701'; s uuid; k catalog.skus; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M';
  perform pg_temp.fee(shop, 24000, 'h1-fee');                                   -- fee held = brand cost of G + F
  s := pg_temp.mk_order(shop, 'first', 'received', 2); perform pg_temp.pack(s, 'H1FSTBOX01', 'H1GPIECE01');
  insert into inventory.boxes (serial, org_id, kind, status, box_no, box_count, addressed_to) values ('H1FSTBOX02', k.org_id, 'dispatch', 'received', 2, 2, shop);
  insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by) values ('H1FSTBOX02', s, (select id from orders.order_lines where sub_order_id = s), k.org_id, 2, array['H1FPIECE01'], '00000000-0000-0000-0000-0000000000c1');
  insert into inventory.pieces (serial, org_id, sku_id, status, box_serial) values ('H1FPIECE01', k.org_id, k.id, 'packed', 'H1FSTBOX02');
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at) values ('H1FPIECE01', 'H1FSTBOX02', k.org_id, '00000000-0000-0000-0000-0000000000c1', 'pack', 'accepted', 't', now());
  update inventory.pieces set status = 'received', holder_org_id = shop, received_at = now() - interval '10 days' where serial in ('H1GPIECE01', 'H1FPIECE01');
  -- refill money left over: a refill piece (brand ₹120) was paid and then accepted back in a Replace return
  perform ledger.post_entry('refill_paid', 'h1-refill', now(), null, 'Refill', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 12000),
    jsonb_build_object('org_id', shop, 'account', 'stock_clearing', 'side', 'credit', 'paise', 12000)));
  insert into orders.returns (org_id, brand_id, purpose, box_serial, pieces, mrp_paise, status, accepted, missing, accepted_mrp, refund_paise, created_by, inspected_at, refill_left_paise)
    values (shop, k.org_id, 'replace', 'H1RETREP01', array['H1RPIECE01'], k.mrp_paise, 'inspected', array['H1RPIECE01'], '{}', k.mrp_paise, 0, '00000000-0000-0000-0000-0000000000c1', now(), 12000);
  -- the replacement order (brand ₹120) is placed
  perform pg_temp.mk_order(shop, 'replace', 'placed', 1);
  -- exit: piece F goes back in a return box
  insert into inventory.boxes (serial, org_id, kind, status, addressed_to, box_no, box_count) values ('H1RETEXT01', shop, 'return', 'dispatched', k.org_id, 1, 1);
  update inventory.pieces set status = 'returned', box_serial = 'H1RETEXT01' where serial = 'H1FPIECE01';
  insert into orders.returns (id, org_id, brand_id, purpose, box_serial, pieces, mrp_paise, status, created_by)
    values ('30000000-0000-0000-0000-00000000c701', shop, k.org_id, 'exit', 'H1RETEXT01', array['H1FPIECE01'], k.mrp_paise, 'sent', '00000000-0000-0000-0000-0000000000c1');
  assert settle.fee_reserved(shop) = 24000, 'replacement order paid by left-over refill money is not reserved from the fee: ' || settle.fee_reserved(shop);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare r jsonb; begin
  r := orders.inspect_return('30000000-0000-0000-0000-00000000c701', array['H1FPIECE01']);
  assert (r ->> 'fee_refund_paise')::bigint = 12000, 'exit refund is not cut by the replacement order: ' || (r ->> 'fee_refund_paise');
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ declare shop uuid := '10000000-0000-0000-0000-00000000c701'; begin
  -- later: the replacement arrives and both it and G pass day 30
  update orders.sub_orders set status = 'received' where franchisee_id = shop and status = 'placed';
  perform pg_temp.pack((select id from orders.sub_orders where franchisee_id = shop and total_mrp_paise = 30000 and order_id in (select id from orders.b2b_orders where kind = 'replace')), 'H1REPBOX01', 'H1NPIECE01');
  update inventory.pieces set status = 'received', holder_org_id = shop, received_at = now() - interval '31 days' where serial in ('H1NPIECE01', 'H1GPIECE01');
  perform settle.run_day30(now());
  assert ledger.balance(shop, 'franchisee_fee_held') = 0 and ledger.balance(shop, 'stock_clearing') = 0, 'brands paid, nothing left behind';
  assert not has_function_privilege('authenticated', 'orders.fee_goods_not_received_by_kind(uuid)', 'execute'), 'helper closed';
  raise notice 'ok: replacement goods paid by left-over refill money are not reserved from the fee (H1)';
end $$;
-- Review of 0047: the lower reserve never leaves a brand cost to QAPDA. Left-over ₹120 < replacement ₹240 (one piece held,
-- one on the way); everything the fee shows as free is taken out before each day-30 close; the fee still covers the rest.
-- Rolled back so the future-dated day-30 runs do not close other checks' pieces.
begin;
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000c702', 'franchisee', 'Shop H1b (0047)', 'approved');
create or replace function pg_temp.piece2(sub uuid, serial text, no int, received_days_ago int) returns void language plpgsql as $$
declare k catalog.skus; s orders.sub_orders; b text := 'B' || serial; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M'; select * into s from orders.sub_orders where id = sub;
  insert into inventory.boxes (serial, org_id, kind, status, box_no, box_count, addressed_to) values (b, k.org_id, 'dispatch', 'sealed', no, s.pieces, s.franchisee_id);
  insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by) values (b, sub, (select id from orders.order_lines where sub_order_id = sub), k.org_id, no, array[serial], '00000000-0000-0000-0000-0000000000c1');
  insert into inventory.pieces (serial, org_id, sku_id, status, box_serial) values (serial, k.org_id, k.id, 'dispatched', b);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at) values (serial, b, k.org_id, '00000000-0000-0000-0000-0000000000c1', 'pack', 'accepted', 't', now());
  if received_days_ago is not null then
    update inventory.pieces set status = 'received', holder_org_id = s.franchisee_id, received_at = now() - make_interval(days => received_days_ago) where inventory.pieces.serial = piece2.serial;
  end if;
end $$;
do $$ declare shop uuid := '10000000-0000-0000-0000-00000000c702'; s uuid; r uuid; k catalog.skus; free bigint; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M';
  perform pg_temp.fee(shop, 36000, 'h1b-fee');
  s := pg_temp.mk_order(shop, 'first', 'received', 1); perform pg_temp.piece2(s, 'H1BG01', 1, 10);
  perform ledger.post_entry('refill_paid', 'h1b-refill', now(), null, 'Refill', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 12000),
    jsonb_build_object('org_id', shop, 'account', 'stock_clearing', 'side', 'credit', 'paise', 12000)));
  insert into orders.returns (org_id, brand_id, purpose, box_serial, pieces, mrp_paise, status, accepted, missing, accepted_mrp, refund_paise, created_by, inspected_at, refill_left_paise)
    values (shop, k.org_id, 'replace', 'H1BRET01', array['H1BRP01'], k.mrp_paise, 'inspected', array['H1BRP01'], '{}', k.mrp_paise, 0, '00000000-0000-0000-0000-0000000000c1', now(), 12000);
  r := pg_temp.mk_order(shop, 'replace', 'dispatched', 2); perform pg_temp.piece2(r, 'H1BN01', 1, 5); perform pg_temp.piece2(r, 'H1BN02', 2, null);
  assert settle.fee_reserved(shop) = 24000, 'first ₹120 + replacement ₹240 − left-over ₹120: ' || settle.fee_reserved(shop);
  free := settle.fee_free(shop);                                                 -- a due recovery or exit refund takes it all
  perform ledger.post_entry('fee_refund', 'h1b-take', now(), null, 'Take the free fee', jsonb_build_array(
    jsonb_build_object('org_id', shop, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', free),
    jsonb_build_object('org_id', shop, 'account', 'franchisee_payable', 'side', 'credit', 'paise', free)));
  perform settle.run_day30(now() + interval '25 days');                          -- G and N1 close: G from the fee, N1 from left-over
  assert ledger.balance(shop, 'stock_clearing') = 0 and settle.fee_reserved(shop) = 12000 and ledger.balance(shop, 'franchisee_fee_held') = 12000,
    'after the first close the fee still holds what N2 needs';
  update inventory.pieces set status = 'received', holder_org_id = shop, received_at = now() where serial = 'H1BN02';
  update orders.sub_orders set status = 'received' where id = r;
  perform settle.run_day30(now() + interval '31 days');
  assert ledger.balance(shop, 'franchisee_fee_held') = 0 and ledger.balance(shop, 'franchisee_payable') = free,
    'every brand cost paid by the fee or the refill money; nothing charged to the shop';
  raise notice 'ok: a partly covered replacement keeps enough fee reserved through two day-30 closes (review of 0047)';
end $$;
rollback;
