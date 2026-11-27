-- Checks for migration 0042: the customer picks a specific nearby store.
reset role;
select set_config('qapda.m42', (select id from catalog.skus where code = 'CLN-BXT-WHT-M')::text, false);
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare s jsonb := b2c.nearby_shops(12.9716, 77.5946); r jsonb; begin
  assert (select count(*) from jsonb_array_elements(s) x where x ->> 'shop_id' in ('10000000-0000-0000-0000-00000000000f', '10000000-0000-0000-0000-0000000000f3')) = 2, 'both nearby stores listed: ' || s;
  r := b2c.place_order_at('10000000-0000-0000-0000-00000000000f', jsonb_build_array(jsonb_build_object('sku_id', current_setting('qapda.m42'), 'qty', 1)), '12 MG Road, Bengaluru', 12.9716, 77.5946, 'upi');
  perform set_config('qapda.o42', r ->> 'order', false);
  raise notice 'ok: the customer sees nearby stores and orders from the one picked';
end $$;
reset role;
do $$ begin
  assert (select shop_id from b2c.orders where id = current_setting('qapda.o42')::uuid) = '10000000-0000-0000-0000-00000000000f', 'went to the picked store';
end $$;
set role authenticated;
do $$ begin
  begin perform b2c.place_order_at('10000000-0000-0000-0000-0000000000f3', jsonb_build_array(jsonb_build_object('sku_id', current_setting('qapda.m42'), 'qty', 5)), '12 MG Road, Bengaluru', 12.9716, 77.5946, 'upi');
    raise exception 'FAIL: picked store without stock';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: if the picked store lacks the items the customer is told, not silently re-routed';
end $$;
reset role;
