-- Checks for migration 0028: QAPDA price rules, territories with referral share, negotiation.
create temp table if not exists ck as select (select id from catalog.skus where code = 'CLN-BXT-WHT-M') m, (select id from catalog.skus where code = 'CLN-BXT-WHT-S') s;
grant select on ck to authenticated;
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at)
  values ('B2CTEST007', '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), '10000000-0000-0000-0000-00000000000f', 'received', now());
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform catalog.set_price_rule('Mine', 'all', '', 1000, now(), null); raise exception 'FAIL: shop set a price';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only QAPDA sets prices of brand goods';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select set_config('qapda.rule', catalog.set_price_rule('Brand A week', 'brand', '10000000-0000-0000-0000-00000000000a', 1000, now() - interval '1 minute', now() + interval '7 days')::text, false);
-- Shop G's protected territory covers the customer's address; G has no stock, so F fulfils and G earns the referral.
select b2c.set_territory('10000000-0000-0000-0000-0000000000f3', 12.975, 77.598, 1500, 'metro');
do $$ begin
  begin perform b2c.set_territory('10000000-0000-0000-0000-00000000000f', 12.976, 77.599, 1500); raise exception 'FAIL: overlapping territory';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: QAPDA sets a 10%% offer and a protected territory; overlapping territories are refused';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', 'B2CTEST007') ->> 'price_paise')::bigint = 27000, 'POS shows QAPDA''s offer price';
  raise notice 'ok: the shop''s POS rings up at the offer price (₹270 on MRP ₹300)';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare r jsonb; mm jsonb; begin
  mm := (select x from jsonb_array_elements(b2c.nearby(12.975, 77.598)) p, jsonb_array_elements(p -> 'skus') x where x ->> 'sku_id' = (select ck.m::text from ck));
  assert (mm ->> 'price_paise')::bigint = 27000 and (mm ->> 'mrp_paise')::bigint = 30000, 'customer sees ₹270 (MRP ₹300)';
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', (select m from ck), 'qty', 1)), '12 MG Road, Bengaluru', 12.975, 77.598, 'upi');
  assert (r ->> 'items_paise')::bigint = 27000, 'charged the offer price';
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  perform set_config('qapda.o4', r ->> 'order', false);
  raise notice 'ok: the customer pays the offer price';
end $$;
reset role;
do $$ begin
  assert (select shop_id || ':' || home_shop_id from b2c.orders where id = current_setting('qapda.o4')::uuid) = '10000000-0000-0000-0000-00000000000f:10000000-0000-0000-0000-0000000000f3', 'F fulfils, G is home';
  raise notice 'ok: the order goes to the nearest shop with stock; the home shop is recorded';
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare o uuid := current_setting('qapda.o4')::uuid; begin
  perform b2c.accept(o); perform b2c.pick(o, array['B2CTEST007']); perform b2c.handover(o, 'own');
  perform b2c.deliver(o, (select x.otp from b2c.orders x where x.id = o));
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select b2c.settle_due(now() + interval '13 hours');
select catalog.stop_price_rule(current_setting('qapda.rule')::uuid);
reset role;
do $$ declare o uuid := current_setting('qapda.o4')::uuid; begin
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-sale:' || o and a.kind = 'franchisee_payable') = 30000 - 4500, 'shop paid as if sold at MRP less 15%% (QAPDA pays the fee)';
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-sale:' || o and a.kind = 'qapda_online_cut') = 1500, 'QAPDA''s cut absorbs the ₹30 discount';
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-referral:' || o and a.org_id = '10000000-0000-0000-0000-0000000000f3' and l.side = 'credit') = 810, 'home shop G earns 3%% of ₹270';
  assert catalog.selling_price((select m from ck)) = 30000, 'offer stopped: back to MRP';
  raise notice 'ok: the offer is funded from QAPDA''s cut; the home shop earns 3%%; stopping the offer restores MRP';
end $$;

-- Negotiation
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform orders.ask_terms('10000000-0000-0000-0000-00000000000f', 'online_cut', 1000, 'Strong sales'); raise exception 'FAIL: while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'orders.negotiation' and org_id is null;
set role authenticated;
select set_config('qapda.ask', orders.ask_terms('10000000-0000-0000-0000-00000000000f', 'online_cut', 1000, 'Strong sales')::text, false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform orders.decide_terms(current_setting('qapda.ask')::uuid, 'counter', 1200, 'Meet halfway');
  raise notice 'ok: the shop asks for a lower online cut; QAPDA counters at 12%%';
end $$;
reset role;
do $$ begin
  assert (select online_cut_bps from b2c.shop_profiles where org_id = '10000000-0000-0000-0000-00000000000f') = 1200, 'agreed cut stored';
  assert (select count(*) from audit.events where action = 'terms_counter') = 1, 'logged';
  raise notice 'ok: the agreed cut applies from now and is logged';
end $$;
