-- Checks for migration 0045 (review of 0038 / 0039 / 0043 / 0044, findings G1–G3).
reset role;
select set_config('request.jwt.claim.sub', '', false);
insert into identity.organisations (id, kind, name, status) values
  ('10000000-0000-0000-0000-000000004501', 'franchisee', 'Shop G1', 'approved'),
  ('10000000-0000-0000-0000-000000004502', 'franchisee', 'Shop G2', 'approved'),
  ('10000000-0000-0000-0000-000000004503', 'franchisee', 'Shop G3', 'approved');

-- An order of one kind for a shop: one line of one SKU, one packed box. Returns the box serial.
create or replace function pg_temp.order_box(shop uuid, kind text, box text, sub_status text) returns text language plpgsql as $$
declare o uuid; s uuid; l uuid; k catalog.skus; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M';
  insert into orders.b2b_orders (org_id, kind, status, total_mrp_paise, limit_paise, placed_by) values (shop, kind, 'placed', k.mrp_paise, 0, '00000000-0000-0000-0000-0000000000c1') returning id into o;
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces) values (o, k.org_id, shop, sub_status, k.mrp_paise, k.brand_rate_paise, 1) returning id into s;
  insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, product_id, product_name, boxes, pieces_per_box, contents, box_mrp_paise, line_mrp_paise)
    select s, k.org_id, u.id, u.code, u.product_id, 'G', 1, 1, '[]', k.mrp_paise, k.mrp_paise from catalog.selling_units u where u.code = 'CLN-BXT-SP' returning id into l;
  insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise, refill_price_paise)
    values (l, s, k.org_id, k.id, k.code, 1, k.mrp_paise, k.brand_rate_paise, case when kind = 'refill' then k.mrp_paise - k.mrp_paise * 35 / 100 else 0 end);
  if box is not null then
    insert into inventory.boxes (serial, org_id, kind, status, box_no, box_count) values (box, k.org_id, 'dispatch', 'dispatched', 1, 1);
    insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by) values (box, s, l, k.org_id, 1, '{}', '00000000-0000-0000-0000-0000000000c1');
  end if;
  return box;
end $$;
-- A piece in that box: received `days` ago, or (days null) still on the way.
create or replace function pg_temp.piece(serial text, shop uuid, box text, days int) returns void language plpgsql as $$
declare k catalog.skus; begin
  select * into k from catalog.skus where code = 'CLN-BXT-WHT-M';
  insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at, box_serial)
    values (serial, k.org_id, k.id, case when days is null then null else shop end, case when days is null then 'dispatched' else 'received' end,
            case when days is null then null else now() - make_interval(days => days) end, case when days is null then box end);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at)
    values (serial, box, k.org_id, '00000000-0000-0000-0000-0000000000c1', 'pack', 'accepted', 't45', now());
end $$;
create or replace function pg_temp.arrive(serial text, shop uuid, days int) returns void language sql as $$
  update inventory.pieces set holder_org_id = shop, status = 'received', received_at = now() - make_interval(days => days), box_serial = null where serial = $1
$$;

-- G1: a replacement piece closing at day 30 must not spend the money of refill pieces not yet delivered.
do $$ declare shop uuid := '10000000-0000-0000-0000-000000004501'; rate bigint := (select brand_rate_paise from catalog.skus where code = 'CLN-BXT-WHT-M');
              fee0 bigint;
begin
  perform ledger.post_entry('franchisee_fee_paid', 't45-fee-1', now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', shop, 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 100000)));
  perform pg_temp.order_box(shop, 'replace', 'T45REPBX01', 'received');
  perform pg_temp.piece('T45REPL001', shop, 'T45REPBX01', 31);
  perform pg_temp.order_box(shop, 'refill', 'T45REFBX01', 'dispatched');
  perform pg_temp.piece('T45REFL001', shop, 'T45REFBX01', null);
  perform ledger.post_entry('refill_paid', 't45-refill-1', now(), null, 'Refill', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', rate),
    jsonb_build_object('org_id', shop, 'account', 'stock_clearing', 'side', 'credit', 'paise', rate)));
  assert settle.refill_money_free(shop) = 0, 'money of undelivered refill pieces is not left-over money: ' || settle.refill_money_free(shop);
  fee0 := ledger.balance(shop, 'franchisee_fee_held');
  perform settle.run_day30(now());
  assert ledger.balance(shop, 'franchisee_fee_held') = fee0 - rate, 'the replacement piece is paid from the fee';
  perform pg_temp.arrive('T45REFL001', shop, 31);
  perform settle.run_day30(now());
  assert ledger.balance(shop, 'stock_clearing') = 0, 'stock clearing never goes negative: ' || ledger.balance(shop, 'stock_clearing');
  raise notice 'ok: left-over refill money is only what Replace returns of refill pieces left (G1)';
end $$;

-- G2: fee-funded goods ordered or on the way are reserved; a due recovery cannot take their fee.
do $$ declare shop uuid := '10000000-0000-0000-0000-000000004502'; rate bigint := (select brand_rate_paise from catalog.skus where code = 'CLN-BXT-WHT-M');
              run uuid := gen_random_uuid();
begin
  perform ledger.post_entry('franchisee_fee_paid', 't45-fee-2', now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 2 * rate),
    jsonb_build_object('org_id', shop, 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 2 * rate)));
  perform pg_temp.order_box(shop, 'upgrade', 'T45UPGBX01', 'dispatched');
  perform pg_temp.piece('T45UPGR001', shop, 'T45UPGBX01', null);          -- dispatched, not yet received
  perform pg_temp.order_box(shop, 'replace', null, 'placed');               -- ordered, not yet packed
  assert settle.fee_reserved(shop) = 2 * rate, 'reserve covers goods on the way and ordered: ' || settle.fee_reserved(shop);
  assert settle.fee_free(shop) = 0, 'nothing free';
  perform ledger.post_entry('reverse_freight', 't45-owe-2', now(), null, 'Owed', jsonb_build_array(
    jsonb_build_object('org_id', shop, 'account', 'franchisee_payable', 'side', 'debit', 'paise', rate),
    jsonb_build_object('org_id', null, 'account', 'qapda_freight', 'side', 'credit', 'paise', rate)));
  insert into settle.runs (id, cutoff) values (run, now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction, due_by)
    values ('20000000-0000-0000-0000-000000004502', run, shop, 'franchisee', rate, 'due', now() - interval '1 day');
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert settle.recover_due('20000000-0000-0000-0000-000000004502') = 0, 'the reserved fee is not used to recover a due';
  raise notice 'ok: fee-funded goods ordered or on the way are reserved (G2)';
end $$;
reset role;

-- G3: a started payout is recorded even if a day-30 fee shortfall charged the shop meanwhile.
select set_config('request.jwt.claim.sub', '', false);
do $$ declare shop uuid := '10000000-0000-0000-0000-000000004503'; run uuid := gen_random_uuid(); begin
  perform pg_temp.order_box(shop, 'first', 'T45FSTBX01', 'received');
  perform pg_temp.piece('T45FRST001', shop, 'T45FSTBX01', 31);              -- no fee left: day 30 charges the shop
  perform ledger.post_entry('online_sale', 't45-owed-3', now(), null, 'Owed to shop', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', shop, 'account', 'franchisee_payable', 'side', 'credit', 'paise', 100000)));
  insert into settle.runs (id, cutoff) values (run, now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction) values ('20000000-0000-0000-0000-000000004503', run, shop, 'franchisee', 100000, 'payout');
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select settle.start_payout('20000000-0000-0000-0000-000000004503');
reset role;
select set_config('request.jwt.claim.sub', '', false);
select settle.run_day30(now()) is not null;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform settle.mark_paid('20000000-0000-0000-0000-000000004503', 'UTR45');
  assert (select status from settle.statements where id = '20000000-0000-0000-0000-000000004503') = 'paid', 'the transfer is recorded';
  raise notice 'ok: a started payout is always recorded; the shortfall is left for the next run as a due (G3)';
end $$;
reset role;
do $$ begin
  assert ledger.balance('10000000-0000-0000-0000-000000004503', 'franchisee_payable') < 0, 'the shop now owes the day-30 shortfall';
  assert not has_function_privilege('authenticated', 'orders.fee_goods_not_received(uuid)', 'execute'), 'helper closed';
  assert not has_function_privilege('authenticated', 'orders.refill_left(uuid)', 'execute'), 'helper closed';
  assert not has_function_privilege('authenticated', 'inventory.unreceived_in_boxes(text[])', 'execute'), 'helper closed';
end $$;
