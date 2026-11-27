-- Checks from the fresh review of 0047 (docs/reviews/money-review-pr2.md, "Review of 0047"). No migration: they pin down
-- that the fee reserved for replacement goods is exactly what day 30 takes from the fee, in the edge cases reviewed.
reset role; select set_config('request.jwt.claim.sub', '', false) \g /dev/null
-- order with n pieces of sku `code`, given kind/status; returns sub_order id
create function pg_temp.ord(shop uuid, code text, kind text, st text, n int) returns uuid language plpgsql as $$
declare o uuid; s uuid; k catalog.skus; begin
  select * into k from catalog.skus where catalog.skus.code = ord.code;
  insert into orders.b2b_orders (org_id, kind, status, total_mrp_paise, limit_paise, placed_by, paid_at) values (shop, kind, case when st='cancelled' then 'cancelled' else 'placed' end, n*k.mrp_paise, 0, '00000000-0000-0000-0000-0000000000c1', case when kind='refill' then now() end) returning id into o;
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces, total_pay_paise) values (o, k.org_id, shop, st, n*k.mrp_paise, n*k.brand_rate_paise, n, case when kind='refill' then n*k.mrp_paise*60/100 end) returning id into s;
  insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, product_id, product_name, boxes, pieces_per_box, contents, box_mrp_paise, line_mrp_paise)
    select s, k.org_id, u.id, u.code, u.product_id, 'G', n, 1, '[]', k.mrp_paise, n*k.mrp_paise from catalog.selling_units u where u.code = 'CLN-BXT-SP';
  insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise, refill_price_paise)
    select (select id from orders.order_lines where sub_order_id = s), s, k.org_id, k.id, k.code, n, k.mrp_paise, k.brand_rate_paise, case when kind = 'refill' then k.mrp_paise * 60 / 100 end;
  return s;
end $$;
-- pack one piece of the sub-order's sku into a new box; piece status given; received `days` ago if received
create function pg_temp.piece(sub uuid, serial text, st text, days int) returns void language plpgsql as $$
declare s orders.sub_orders; x orders.line_skus; box text := 'BX' || serial; begin
  select * into s from orders.sub_orders where id = sub; select * into x from orders.line_skus where sub_order_id = sub;
  insert into inventory.boxes (serial, org_id, kind, status, box_no, box_count, addressed_to) values (box, x.org_id, 'dispatch', case when st in ('received','sold') then 'received' else 'dispatched' end, 1, 1, s.franchisee_id);
  insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by) values (box, sub, x.line_id, x.org_id, 1, array[serial], '00000000-0000-0000-0000-0000000000c1');
  insert into inventory.pieces (serial, org_id, sku_id, status, box_serial, holder_org_id, received_at) values (serial, x.org_id, x.sku_id, st, box,
     case when st in ('received','sold') then s.franchisee_id end, case when st in ('received','sold') then now() - make_interval(days => days) end);
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at) values (serial, box, x.org_id, '00000000-0000-0000-0000-0000000000c1', 'pack', 'accepted', 't', now() - interval '40 days');
end $$;
create function pg_temp.post(shop uuid, acct text, paise bigint, key text) returns void language sql as $$
  select ledger.post_entry(case when acct='franchisee_fee_held' then 'franchisee_fee_paid' else 'refill_paid' end, key, now(), null, 'fx', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', paise),
    jsonb_build_object('org_id', shop, 'account', acct, 'side', 'credit', 'paise', paise)));
$$;
-- an inspected Replace return leaving `left` refill money
create function pg_temp.repret(shop uuid, box text, lft bigint) returns void language sql as $$
  insert into orders.returns (org_id, brand_id, purpose, box_serial, pieces, mrp_paise, status, accepted, missing, accepted_mrp, refund_paise, created_by, inspected_at, refill_left_paise)
    values (shop, '10000000-0000-0000-0000-00000000000a', 'replace', box, array['X'||box], 30000, 'inspected', array['X'||box], '{}', 30000, 0, '00000000-0000-0000-0000-0000000000c1', now(), lft);
$$;
create function pg_temp.st(shop uuid) returns text language sql as $$
  select format('fee=%s reserved=%s free=%s refillfree=%s sc=%s payable=%s', ledger.balance(shop,'franchisee_fee_held'), settle.fee_reserved(shop), settle.fee_free(shop),
    settle.refill_money_free(shop), ledger.balance(shop,'stock_clearing'), ledger.balance(shop,'franchisee_payable'));
$$;
create function pg_temp.shop(n text) returns uuid language sql as $$
  insert into identity.organisations (id, kind, name, status) values (('10000000-0000-0000-0000-00000000e' || n)::uuid, 'franchisee', 'R' || n, 'approved') returning id;
$$;
do $$ declare sh uuid; s uuid; begin
  -- 1. Two brands' replacement pieces and first stock close in one run; ₹120 left over is shared across brands.
  sh := pg_temp.shop('a01');
  perform pg_temp.post(sh, 'franchisee_fee_held', 26000, 'r47-a-fee'); perform pg_temp.post(sh, 'stock_clearing', 12000, 'r47-a-sc'); perform pg_temp.repret(sh, 'R47ARET1', 12000);
  s := pg_temp.ord(sh, 'CLN-BXT-WHT-M', 'first', 'received', 1); perform pg_temp.piece(s, 'R47APF1', 'received', 31);
  s := pg_temp.ord(sh, 'CLN-BXT-WHT-M', 'replace', 'received', 1); perform pg_temp.piece(s, 'R47APR1', 'sold', 31);
  s := pg_temp.ord(sh, 'BB-VST-BLK-L', 'replace', 'received', 1); perform pg_temp.piece(s, 'R47APR2', 'received', 31);
  assert settle.fee_reserved(sh) = 26000, 'two brands: reserve = 120 + 120 + 140 - 120 left over: ' || settle.fee_reserved(sh);
  perform settle.run_day30(now());
  assert ledger.balance(sh, 'franchisee_fee_held') = 0 and ledger.balance(sh, 'stock_clearing') = 0 and ledger.balance(sh, 'franchisee_payable') = 0,
    'two brands: day 30 took exactly the reserve, nothing charged to the shop';
  -- 2. Unused left-over refill money does not free fee reserved for other goods (decision 0034 §3: only the fee comes back).
  sh := pg_temp.shop('b01');
  perform pg_temp.post(sh, 'franchisee_fee_held', 12000, 'r47-b-fee'); perform pg_temp.post(sh, 'stock_clearing', 12000, 'r47-b-sc'); perform pg_temp.repret(sh, 'R47BRET1', 12000);
  s := pg_temp.ord(sh, 'CLN-BXT-WHT-M', 'first', 'received', 1); perform pg_temp.piece(s, 'R47BPF1', 'received', 10);
  assert settle.fee_reserved(sh) = 12000 and settle.fee_free(sh) = 0, 'unused left-over never lowers the reserve of first stock: ' || settle.fee_reserved(sh);
  -- 3. Before 0045 a replacement spent refill money that was not left over (use recorded by the backfill): the next
  --    replacement is fully reserved from the fee, and at day 30 nothing is short.
  sh := pg_temp.shop('c01');
  perform pg_temp.post(sh, 'franchisee_fee_held', 12000, 'r47-c-fee');
  s := pg_temp.ord(sh, 'CLN-BXT-WHT-M', 'refill', 'received', 1); perform pg_temp.piece(s, 'R47CPP1', 'received', 31); perform pg_temp.post(sh, 'stock_clearing', 12000, 'r47-c-refill');
  perform ledger.post_entry('piece_day30_close', 'day30:00000000-0000-0000-0000-0000000f0f47:10000000-0000-0000-0000-00000000000a:' || sh || ':replace', now(), null, 'old', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'account', 'brand_payable', 'side', 'credit', 'paise', 12000),
    jsonb_build_object('org_id', sh, 'account', 'stock_clearing', 'side', 'debit', 'paise', 12000)));
  insert into settle.refill_money_uses (day30_run, org_id, paise) values ('00000000-0000-0000-0000-0000000f0f47', sh, 12000);
  perform pg_temp.post(sh, 'stock_clearing', 12000, 'r47-c-refill2'); perform pg_temp.repret(sh, 'R47CRET1', 12000);
  s := pg_temp.ord(sh, 'CLN-BXT-WHT-M', 'replace', 'received', 1); perform pg_temp.piece(s, 'R47CPN1', 'received', 31);
  assert settle.fee_reserved(sh) = 12000, 'old use: replacement fully reserved: ' || settle.fee_reserved(sh);
  perform settle.run_day30(now());
  assert ledger.balance(sh, 'franchisee_fee_held') = 0 and ledger.balance(sh, 'stock_clearing') = 0 and ledger.balance(sh, 'franchisee_payable') = 0, 'old use: nothing short at day 30';
  raise notice 'ok: replacement reserve equals what day 30 takes (several brands, unused left-over, old use)';
end $$;
