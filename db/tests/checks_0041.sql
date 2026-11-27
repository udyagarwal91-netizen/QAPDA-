-- Checks for migration 0041: shops see campaigns; own goods opted in or out.
reset role;
create temp table t41 as select id item, code, price_paise from catalog.own_items where org_id = '10000000-0000-0000-0000-00000000000f' and active and stock > 0 limit 1;
grant select on t41 to authenticated;
do $$ begin assert (select count(*) from t41) = 1, 'shop F has an own product'; end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select set_config('qapda.r41', catalog.set_price_rule('Festive 20', 'all', '', 2000, now() - interval '1 minute', now() + interval '3 days')::text, false);
select set_config('qapda.b41', catalog.set_price_rule('Brand A week', 'brand', '10000000-0000-0000-0000-00000000000a', 1000, now() + interval '1 day', now() + interval '3 days')::text, false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare c jsonb := catalog.my_campaigns('10000000-0000-0000-0000-00000000000f'); p bigint := (select price_paise from t41); begin
  assert (select count(*) from jsonb_array_elements(c) x where x ->> 'id' in (current_setting('qapda.r41'), current_setting('qapda.b41'))) = 2, 'the shop sees live and coming campaigns';
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', (select code from t41)) ->> 'price_paise')::bigint = p, 'own goods not in until opted in';
  perform catalog.campaign_optin('10000000-0000-0000-0000-00000000000f', current_setting('qapda.r41')::uuid, true);
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', (select code from t41)) ->> 'price_paise')::bigint = p - (p * 2000 + 5000) / 10000, 'opted in: 20% off';
  begin perform catalog.campaign_optin('10000000-0000-0000-0000-00000000000f', current_setting('qapda.b41')::uuid, true); raise exception 'FAIL: opted own goods into a brand campaign';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform catalog.campaign_optin('10000000-0000-0000-0000-00000000000f', current_setting('qapda.r41')::uuid, false);
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', (select code from t41)) ->> 'price_paise')::bigint = p, 'opted out: own price again';
  raise notice 'ok: shops see QAPDA campaigns before and while they run and opt their own goods in or out';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select catalog.stop_price_rule(current_setting('qapda.r41')::uuid);
select catalog.stop_price_rule(current_setting('qapda.b41')::uuid);
reset role;
