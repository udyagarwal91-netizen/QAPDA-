-- Checks for migration 0023: online orders — customer catalogue, order, payment, pick, rider, delivery code, settlement.
-- Builds on checks_0022. Shop F gets four pieces received today; a customer and a QAPDA rider log in.
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at)
  select s, '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = c), '10000000-0000-0000-0000-00000000000f', 'received', now()
    from (values ('B2CTEST001', 'CLN-BXT-WHT-M'), ('B2CTEST002', 'CLN-BXT-WHT-M'), ('B2CTEST003', 'CLN-BXT-WHT-M'), ('B2CTEST004', 'CLN-BXT-WHT-S')) v(s, c);
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000c9', '919000000077'), ('00000000-0000-0000-0000-0000000000c8', '919000000078'),
  ('00000000-0000-0000-0000-0000000000d9', '919000000088');
create temp table if not exists ck as select (select id from catalog.skus where code = 'CLN-BXT-WHT-M') m, (select id from catalog.skus where code = 'CLN-BXT-WHT-S') s;
grant select on ck to authenticated;

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform b2c.set_shop('10000000-0000-0000-0000-00000000000f', 12.9716, 77.5946, '560001', true, true); raise exception 'FAIL: online while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: online selling is off until switched on';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'b2c.orders' and org_id is null;
set role authenticated;
select b2c.set_shop('10000000-0000-0000-0000-00000000000f', 12.9716, 77.5946, '560001', true, true);

-- The customer sees what is in stock nearby, and nothing far away.
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare n jsonb := b2c.nearby(12.975, 77.598); mm jsonb; begin
  mm := (select x from jsonb_array_elements(n) p, jsonb_array_elements(p -> 'skus') x where x ->> 'sku_id' = (select ck.m::text from ck));
  assert (mm ->> 'in_stock')::int >= 3 and (mm ->> 'price_paise')::bigint = 30000, 'White M in stock nearby at MRP';

  assert jsonb_array_length(b2c.nearby(28.61, 77.21)) = 0, 'nothing in Delhi';
  assert b2c.delivery_fee(40000) = 4000 and b2c.delivery_fee(90000) = 2000 and b2c.delivery_fee(150000) = 0, 'delivery fee by price slab';
  raise notice 'ok: the customer sees goods in stock at shops in range, at QAPDA''s price; delivery fee by slab';
end $$;

-- Order: 2 × White M + 1 × White S → ₹900 + ₹20 delivery, paid through the (test) gateway by the customer.
do $$ declare r jsonb; begin
  begin perform b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', (select m from ck), 'qty', 50)), '12 MG Road, Bengaluru', 12.975, 77.598, 'upi'); raise exception 'FAIL: 50 pieces';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', (select m from ck), 'qty', 2), jsonb_build_object('sku_id', (select s from ck), 'qty', 1)),
       '12 MG Road, Bengaluru', 12.975, 77.598, 'upi');
  assert (r ->> 'items_paise')::bigint = 90000 and (r ->> 'delivery_fee_paise')::bigint = 2000 and (r ->> 'total_paise')::bigint = 92000, 'totals';
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  assert (select status from b2c.orders where id = (r ->> 'order')::uuid) = 'placed', 'paid → placed';
  perform set_config('qapda.o1', r ->> 'order', false);
  raise notice 'ok: the customer orders and pays through the gateway; no cash on delivery';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', false);
do $$ begin
  assert (select count(*) from b2c.orders) = 0, 'another customer sees nothing';
  raise notice 'ok: a customer sees only their own orders';
end $$;

-- Shop: accept, pick by scanning (wrong size refused), hand to a QAPDA rider.
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare o uuid := current_setting('qapda.o1')::uuid; begin
  perform b2c.accept(o);
  begin perform b2c.pick(o, array['B2CTEST001', 'B2CTEST002', 'B2CTEST003']); raise exception 'FAIL: wrong sizes picked';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform b2c.pick(o, array['B2CTEST001', 'B2CTEST002', 'B2CTEST004']);
  assert (select count(*) from inventory.pieces where serial in ('B2CTEST001', 'B2CTEST002', 'B2CTEST004') and status = 'sold') = 3, 'picked pieces sold';
  perform b2c.handover(o, 'qapda');
  assert (select status from b2c.orders where id = o) = 'ready_for_pickup', 'waiting for a rider';
  raise notice 'ok: the shop accepts, picks the exact sizes by scanning, and calls a QAPDA rider';
end $$;

-- QAPDA adds a rider; the rider accepts, scans at pickup, delivers with the customer's code.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select set_config('qapda.rider', b2c.add_rider('Ravi (test rider)', '9000000088')::text, false);
reset role;
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000d9', current_setting('qapda.rider')::uuid, 'rider');
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000d9', false);
do $$ declare o uuid := current_setting('qapda.o1')::uuid; r uuid := current_setting('qapda.rider')::uuid; j jsonb; begin
  j := b2c.rider_jobs(r, 12.97, 77.59);
  assert jsonb_array_length(j) = 1 and (j -> 0 ->> 'earning_paise')::bigint = 3000, 'one job, ₹30';
  perform b2c.rider_accept(r, o);
  begin perform b2c.rider_pickup(r, o, array['B2CTEST001']); raise exception 'FAIL: picked up the wrong pieces';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform b2c.rider_pickup(r, o, array['B2CTEST004', 'B2CTEST002', 'B2CTEST001']);
  begin perform b2c.deliver(o, '0000x'); raise exception 'FAIL: wrong code accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: the rider takes the job, scans the exact pieces at pickup; a wrong code is refused';
end $$;
reset role;
select set_config('qapda.otp', (select otp from b2c.orders where id = current_setting('qapda.o1')::uuid), false);
set role authenticated;
do $$ declare o uuid := current_setting('qapda.o1')::uuid; begin
  perform b2c.deliver(o, current_setting('qapda.otp'));
  assert (select status from b2c.orders where id = o) = 'delivered', 'delivered';
  raise notice 'ok: delivered with the customer''s 4-digit code';
end $$;

-- 12 hours later the money settles: QAPDA cut 15% + gateway fee; the shop gets the rest; the rider ₹30.
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert b2c.settle_due(now()) = 0, 'not before the return window';
  assert b2c.settle_due(now() + interval '13 hours') = 1, 'settled after 12 hours';
  raise notice 'ok: an online order settles only after its 12-hour return window';
end $$;
reset role;
do $$ declare o uuid := current_setting('qapda.o1')::uuid; begin
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-sale:' || o and a.kind = 'franchisee_payable') = 90000 - 13500, 'shop gets ₹900 − 15%; QAPDA pays the ₹18.40 fee';
  assert ledger.balance(current_setting('qapda.rider')::uuid, 'rider_payable') = 3000, 'rider owed ₹30';
  assert ledger.balance(null, 'collections_pending') = 0, 'customer money fully settled';
  raise notice 'ok: the shop is credited the sale less QAPDA''s cut (QAPDA pays the gateway fee); the rider is owed ₹30; nothing left pending';
end $$;

-- A paid order cancelled by the customer before the shop accepts is refunded in full.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare r jsonb; begin
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', (select m from ck), 'qty', 1)), '12 MG Road, Bengaluru', 12.975, 77.598, 'card');
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  perform b2c.cancel((r ->> 'order')::uuid, 'Changed my mind');
  assert (select status from b2c.orders where id = (r ->> 'order')::uuid) = 'cancelled', 'cancelled';
  raise notice 'ok: the customer can cancel before the shop accepts';
end $$;
reset role;
do $$ begin
  assert ledger.balance(null, 'collections_pending') = 0, 'refund reverses the held payment';
  raise notice 'ok: a cancelled paid order is refunded in full';
end $$;
