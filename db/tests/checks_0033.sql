-- Checks for migration 0033: offline POS — price pack, sync once, problems when a piece is gone.
reset role;
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
  ('OFFLINE001', '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), '10000000-0000-0000-0000-00000000000f', 'received', now());
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform pos.offline_pack('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: offline while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
reset role;
update config.feature_switches set enabled = true where key in ('pos.offline', 'pos.sales') and org_id is null;
set role authenticated;
do $$ declare pk jsonb := pos.offline_pack('10000000-0000-0000-0000-00000000000f'); pc jsonb; r jsonb; begin
  pc := (select x from jsonb_array_elements(pk -> 'pieces') x where x ->> 'serial' = 'OFFLINE001');
  assert pc is not null and (pc ->> 'price_paise')::bigint > 0, 'the piece is in the pack with its price';
  perform set_config('qapda.offp', pc ->> 'price_paise', false);
  r := pos.sync_offline_sale('10000000-0000-0000-0000-00000000000f', 'OFF-TEST-0001', array['OFFLINE001'], now() - interval '1 hour', (pc ->> 'price_paise')::bigint);
  assert r ->> 'status' = 'synced' and r ->> 'invoice_no' is not null, r::text;
  assert (pos.sync_offline_sale('10000000-0000-0000-0000-00000000000f', 'OFF-TEST-0001', array['OFFLINE001'], now() - interval '1 hour', (pc ->> 'price_paise')::bigint) ->> 'sale') = r ->> 'sale', 'sent twice = one bill';
  assert (select count(*) from pos.sales where client_ref = 'OFF-TEST-0001') = 1, 'one bill';
  raise notice 'ok: an offline cash bill syncs once, gets a GST invoice number, and a resend does not double it';
  r := pos.sync_offline_sale('10000000-0000-0000-0000-00000000000f', 'OFF-TEST-0002', array['OFFLINE001'], now(), (pc ->> 'price_paise')::bigint);
  assert r ->> 'status' = 'problem' and r ->> 'reason' like '%sold%', r::text;
  assert (select count(*) from pos.offline_problems where client_ref = 'OFF-TEST-0002') = 1, 'problem recorded';
  raise notice 'ok: a piece sold twice while offline is set aside as a problem, not billed';
  begin perform pos.sync_offline_sale('10000000-0000-0000-0000-00000000000f', 'OFF-OLD-0003', array['X'], now() - interval '40 days', 100); raise exception 'FAIL: 40-day-old bill';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  begin perform pos.sync_offline_sale('10000000-0000-0000-0000-00000000000f', 'OFF-TEST-0009', array['OFFLINE001'], now(), 100); raise exception 'FAIL: other shop synced';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from pos.offline_problems where org_id = '10000000-0000-0000-0000-00000000000f') = 0, 'G cannot see F''s problems';
  raise notice 'ok: only the shop''s own team can send or see its offline bills';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform pos.resolve_offline_problem((select id from pos.offline_problems where client_ref = 'OFF-TEST-0002'), 'Shop returned the cash to the customer');
  assert (select resolved_at is not null from pos.offline_problems where client_ref = 'OFF-TEST-0002'), 'closed';
  raise notice 'ok: QAPDA closes an offline problem with a note';
end $$;
reset role;
