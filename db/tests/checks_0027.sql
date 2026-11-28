-- Checks for migration 0027: own products online — request, QAPDA approval, customer catalogue, mixed order, service charge.
-- Builds on checks_0018 (F's own "Cotton socks", ₹99) and checks_0025 (B2CTEST005 White M back on F's shelf).
create temp table if not exists ck as select (select id from catalog.skus where code = 'CLN-BXT-WHT-M') m, (select id from catalog.skus where code = 'CLN-BXT-WHT-S') s;
grant select on ck to authenticated;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
select set_config('qapda.socks', (select id::text from catalog.own_items where org_id = '10000000-0000-0000-0000-00000000000f' and code not like '89%' limit 1), false);
do $$ begin
  begin perform catalog.request_own_online('10000000-0000-0000-0000-00000000000f', current_setting('qapda.socks')::uuid, true); raise exception 'FAIL: while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: own products online are off until switched on';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'b2c.own_online' and org_id is null;
update catalog.own_items set stock = 5, active = true where id = current_setting('qapda.socks')::uuid;
set role authenticated;
do $$ begin
  assert catalog.request_own_online('10000000-0000-0000-0000-00000000000f', current_setting('qapda.socks')::uuid, true) = 'requested', 'requested';
  raise notice 'ok: the owner asks to sell a product online';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ begin
  assert jsonb_array_length(b2c.nearby_own(12.975, 77.598)) = 0, 'not shown before approval';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select catalog.decide_own_online(current_setting('qapda.socks')::uuid, true, null);
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare n jsonb := b2c.nearby_own(12.975, 77.598); r jsonb; begin
  assert jsonb_array_length(n) = 1 and (n -> 0 ->> 'price_paise')::bigint = 9900 and n -> 0 ->> 'shop' = 'Franchisee F', 'socks shown, sold by F, at F''s price';
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('own_item_id', current_setting('qapda.socks'), 'qty', 1), jsonb_build_object('sku_id', (select m from ck), 'qty', 1)),
       '12 MG Road, Bengaluru', 12.975, 77.598, 'upi');
  assert (r ->> 'items_paise')::bigint = 39900 and (r ->> 'delivery_fee_paise')::bigint = 4000, 'socks ₹99 + White M ₹300; ₹40 delivery';
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  perform set_config('qapda.o3', r ->> 'order', false);
  raise notice 'ok: after approval the customer sees the shop''s product and orders it with brand goods';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare o uuid := current_setting('qapda.o3')::uuid; st int := (select stock from catalog.own_items where id = current_setting('qapda.socks')::uuid); begin
  perform b2c.accept(o);
  perform b2c.pick(o, array['B2CTEST005']);
  assert (select stock from catalog.own_items where id = current_setting('qapda.socks')::uuid) = st - 1, 'socks leave own stock at pick';
  perform b2c.handover(o, 'own');
  perform b2c.deliver(o, (select x.otp from b2c.orders x where x.id = o));
  raise notice 'ok: the shop scans the brand piece; its own product leaves its stock; delivered';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ begin
  begin perform b2c.request_return(current_setting('qapda.o3')::uuid, array[(select id from b2c.order_lines where order_id = current_setting('qapda.o3')::uuid and own_item_id is not null)], 'no');
    raise exception 'FAIL: shop product returned online';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: shop products are not returnable online';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select b2c.settle_due(now() + interval '13 hours');
reset role;
do $$ declare o uuid := current_setting('qapda.o3')::uuid; begin
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-sale:' || o and a.kind = 'qapda_service_charge') = 495, '5% service charge on the ₹99 socks';
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-sale:' || o and a.kind = 'franchisee_payable') = 39900 - 4500 - 495, 'shop gets the rest (QAPDA pays the gateway fee)';
  raise notice 'ok: QAPDA takes 15%% on brand goods and a 5%% service charge on the shop''s own goods; the shop gets the rest';
end $$;
