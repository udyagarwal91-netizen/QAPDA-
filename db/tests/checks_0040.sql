-- Checks for migration 0040: suggested online price, customer ratings and complaints, quality watch, pausing a listing.
reset role;
create temp table t40 as
  select l.own_item_id item, l.id line, o.id ord, o.shop_id shop, o.customer_id cust
    from b2c.order_lines l join b2c.orders o on o.id = l.order_id
   where l.own_item_id is not null and o.status in ('delivered', 'completed') limit 1;
grant select on t40 to authenticated;
do $$ begin assert (select count(*) from t40) = 1, 'an own item sold online exists from the 0027 checks'; end $$;
select set_config('qapda.owner40', (select m.user_id::text from identity.memberships m where m.org_id = (select shop from t40) and m.role = 'franchisee_owner' limit 1), false);
select set_config('qapda.cust40', (select cust::text from t40), false);

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform catalog.suggest_online_price((select item from t40), 8900, 'Similar socks sell at ₹89 online');
end $$;
select set_config('request.jwt.claim.sub', current_setting('qapda.owner40'), false);
do $$ begin
  assert catalog.answer_price_suggestion((select item from t40), true) = 8900, 'shop accepts: its price is now ₹89';
  begin perform catalog.answer_price_suggestion((select item from t40), true); raise exception 'FAIL: answered twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform catalog.pause_own_online((select item from t40), true, 'Many complaints'); raise exception 'FAIL: shop paused itself via staff function';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: QAPDA suggests an online price; the shop decides';
end $$;

-- The customer rates the order and complains about the item.
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', current_setting('qapda.cust40'), false);
do $$ begin
  begin perform b2c.rate_order((select ord from t40), 6, null); raise exception 'FAIL: 6 stars';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform b2c.rate_order((select ord from t40), 2, 'Socks tore on first wash', array[(select line from t40)]);
  raise notice 'ok: a customer rates a delivered order and complains about an item';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  begin perform b2c.rate_order((select ord from t40), 5, 'great'); raise exception 'FAIL: someone else rated';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert b2c.own_quality() is null, 'shops do not see the quality watch';
end $$;

-- QAPDA sees the complaint and pauses the listing.
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare q jsonb := b2c.own_quality(); x jsonb; begin
  x := (select e from jsonb_array_elements(q) e where e ->> 'own_item_id' = (select item::text from t40));
  assert (x ->> 'complaints')::int = 1 and (x ->> 'avg_rating')::numeric = 2, x::text;
  perform catalog.pause_own_online((select item from t40), true, 'Complaints about quality — talk to QAPDA');
  raise notice 'ok: QAPDA sees ratings and complaints per own product and pauses the listing';
end $$;
reset role;
do $$ begin
  assert (select online_status from catalog.own_items where id = (select item from t40)) = 'paused', 'paused';
  assert not exists (select 1 from jsonb_array_elements(b2c.nearby_own(12.9716, 77.5946)) e where e ->> 'own_item_id' = (select item::text from t40)), 'no longer shown to customers';
  raise notice 'ok: a paused product is no longer shown online';
end $$;
