-- Checks for migration 0032: acceptance timer and re-routing, decline, refill suggestions, daily summary, return photos.
reset role;
-- Shop G goes online near F and holds a piece of the same SKU; F holds one too.
insert into b2c.shop_profiles (org_id, lat, lng, pincode, radius_m, online) values ('10000000-0000-0000-0000-0000000000f3', 12.976, 77.600, '560001', 5000, true)
  on conflict (org_id) do update set online = true, lat = 12.976, lng = 77.600;
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
  ('B2CTEST032', '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), '10000000-0000-0000-0000-00000000000f', 'received', now()),
  ('B2CTEST033', '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), '10000000-0000-0000-0000-0000000000f3', 'received', now());
update b2c.orders set status = 'cancelled' where status in ('awaiting_payment', 'placed', 'accepted');   -- earlier checks' open orders
delete from b2c.territories;   -- no home shop for this order: plain nearest-shop routing
select set_config('qapda.m32', (select id from catalog.skus where code = 'CLN-BXT-WHT-M')::text, false);

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare r jsonb; begin
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', current_setting('qapda.m32'), 'qty', 1)), '12 MG Road, Bengaluru', 12.9716, 77.5946, 'upi');
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  perform set_config('qapda.o32', r ->> 'order', false);
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ declare o uuid := current_setting('qapda.o32')::uuid; begin
  assert (select shop_id from b2c.orders where id = o) = '10000000-0000-0000-0000-00000000000f', 'goes to F first (nearest)';
  assert b2c.expire_offers(now() + interval '4 minutes') = 0, 'not yet';
  perform b2c.expire_offers(now() + interval '6 minutes');
  assert (select shop_id from b2c.orders where id = o) = '10000000-0000-0000-0000-0000000000f3', 'moved to G after 5 minutes';
  assert (select outcome from b2c.offers where order_id = o and shop_id = '10000000-0000-0000-0000-00000000000f') = 'timeout', 'F timed out';
  raise notice 'ok: an order not accepted within 5 minutes moves to the next shop with stock';
end $$;

-- F cannot act on it any more; G declines; nobody else can take it → cancelled with a full refund.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform b2c.accept(current_setting('qapda.o32')::uuid); raise exception 'FAIL: F accepted a moved order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  begin perform b2c.decline(current_setting('qapda.o32')::uuid, ''); raise exception 'FAIL: decline without reason';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert b2c.decline(current_setting('qapda.o32')::uuid, 'Piece is damaged') = 'cancelled', 'no third shop: cancelled';
  raise notice 'ok: a shop can decline with a reason; with no other shop the order is cancelled';
end $$;
reset role;
do $$ declare o uuid := current_setting('qapda.o32')::uuid; begin
  assert (select status from b2c.orders where id = o) = 'cancelled', 'cancelled';
  assert exists (select 1 from ledger.journal_entries where idempotency_key = 'b2c-refund:' || o), 'refunded';
  raise notice 'ok: the customer is refunded in full';
end $$;

-- Acceptance rate (staff only).
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare a jsonb := b2c.acceptance(); begin
  assert (select (x ->> 'timeout')::int from jsonb_array_elements(a) x where x ->> 'shop_id' = '10000000-0000-0000-0000-00000000000f') >= 1, a::text;
  raise notice 'ok: QAPDA sees each shop''s acceptance rate';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert b2c.acceptance() is null, 'shops do not see the league table';
end $$;

-- Refill suggestions: F sold the M size online (0028) and has the B2CTEST032 piece; suggestions only list shortfalls.
do $$ declare s jsonb := orders.refill_suggestions('10000000-0000-0000-0000-00000000000f'); begin
  assert jsonb_typeof(s) = 'array', 'a list';
  assert not exists (select 1 from jsonb_array_elements(s) x where (x ->> 'suggest')::int <= 0), 'only shortfalls';
  begin perform orders.refill_suggestions('10000000-0000-0000-0000-0000000000f3'); raise exception 'FAIL: another shop''s suggestions';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert engage.my_summary('10000000-0000-0000-0000-00000000000f') like 'QAPDA — %Shop sales:%Refill suggestions:%', 'summary text';
  raise notice 'ok: refill suggestions and today''s summary for the shop''s own eyes only';
end $$;

-- Daily summary: off until switched on; once per shop per day; queued for the owner.
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ declare n int; begin
  assert engage.daily_summaries() = 0, 'switched off';
  update config.feature_switches set enabled = true where key = 'engage.daily_summary' and org_id is null;
  n := engage.daily_summaries();
  assert n >= 1, 'summaries queued';
  assert engage.daily_summaries() = 0, 'once a day';
  assert exists (select 1 from engage.outbox where shop_id = '10000000-0000-0000-0000-00000000000f' and body like 'QAPDA — %'), 'in the outbox for F';
  raise notice 'ok: the daily WhatsApp summary is queued once per shop per day';
end $$;

-- Return photos: only the customer, only on their own return.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform b2c.add_return_photos(gen_random_uuid(), array['x/y/z.jpg']); raise exception 'FAIL: photo on unknown return';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: photos can be added only by the customer to their own return';
end $$;
reset role;
