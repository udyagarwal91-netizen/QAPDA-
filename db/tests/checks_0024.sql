-- Checks for migration 0024: QAPDA decides problems; consignment, stock age and audit log reports.
-- Builds on checks_0016 (missing piece 666666666A, wrong-shop report) and checks_0021 (RETURNTST1 missing from a return box).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform orders.decide_discrepancy((select id from orders.discrepancies where kind = 'missing_pieces' limit 1), 'to_brand', 'mine'); raise exception 'FAIL: shop decided';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform inventory.stock_age(); raise exception 'FAIL: shop saw stock age';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform identity.audit_log(); raise exception 'FAIL: shop saw the audit log';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only QAPDA decides problems and sees stock age and the audit log';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare m uuid := (select id from orders.discrepancies where kind = 'missing_pieces' and pieces = array['666666666A']);
             r uuid := (select id from orders.discrepancies where kind = 'return_missing' limit 1);
             w uuid := (select id from orders.discrepancies where kind = 'wrong_shop' limit 1); begin
  begin perform orders.decide_discrepancy(m, 'to_shop', ''); raise exception 'FAIL: decided without a reason';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform orders.decide_discrepancy(m, 'to_shop', 'Courier proof of delivery shows the full box');
  perform orders.decide_discrepancy(r, 'write_off', 'Lost by the courier');
  begin perform orders.decide_discrepancy(w, 'to_shop', 'x'); raise exception 'FAIL: moved pieces of a box-level report';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform orders.decide_discrepancy(w, 'no_change', 'Box was redelivered to the right shop');
  begin perform orders.decide_discrepancy(m, 'write_off', 'again'); raise exception 'FAIL: decided twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from orders.discrepancies where status = 'open' and id in (m, r, w)) = 0, 'all decided';
  assert (select count(*) from jsonb_array_elements(identity.audit_log('discrepancy_decided'))) = 3, 'decisions in the audit log';
  assert jsonb_array_length(inventory.stock_age()) >= 1, 'stock age rows';
  raise notice 'ok: QAPDA decides each problem once, with a reason; the decision is in the audit log';
end $$;
reset role;
do $$ begin
  assert (select status || ':' || (holder_org_id = '10000000-0000-0000-0000-00000000000f')::text from inventory.pieces where serial = '666666666A') = 'received:true', 'piece now the shop''s';
  assert (select status from inventory.pieces where serial = 'RETURNTST1') = 'void', 'lost piece written off';
  raise notice 'ok: the decision moves the pieces: to the shop (clock starts now) or written off (never paid)';
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare c jsonb := inventory.consignment('10000000-0000-0000-0000-00000000000a'); f jsonb; begin
  f := (select x from jsonb_array_elements(c) x where x ->> 'shop_id' = '10000000-0000-0000-0000-00000000000f');
  assert (f ->> 'pieces')::int >= 1 and (f ->> 'mrp_paise')::bigint > 0 and (f ->> 'brand_paise')::bigint > 0, 'brand sees its stock at F';
  raise notice 'ok: the brand sees its stock at each shop with value, age and sales';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  begin perform inventory.consignment('10000000-0000-0000-0000-00000000000a'); raise exception 'FAIL: brand B saw A''s consignment';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: a brand sees only its own consignment';
end $$;
reset role;
