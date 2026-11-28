-- Checks for migration 0026: tier upgrade — compulsory upgrade order of 2 × top-up; refill / replace / refund paused.
-- Builds on checks_0025: F paid ₹10,000; it upgrades to the ₹20,000 tier (top-up ₹10,000 → upgrade order ₹20,000 at MRP).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare c uuid; begin
  c := franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', (select id from franchise.fee_tiers where fee_paise = 2000000 and retired_at is null limit 1),
       'UPGRADE0001', (now() at time zone 'Asia/Kolkata')::date);
  perform set_config('qapda.upclaim', c::text, false);
  assert (select amount_paise from franchise.fee_claims where id = c) = 1000000, 'top-up is the difference';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select franchise.confirm_fee_claim(current_setting('qapda.upclaim')::uuid, 'seen in bank');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb := orders.refill_room('10000000-0000-0000-0000-00000000000f'); begin
  assert (r ->> 'upgrade_due_paise')::bigint = 2000000 and (r ->> 'limit_paise')::bigint = 4000000, 'upgrade order ₹20,000 due; limit ₹40,000';
end $$;
create or replace function pg_temp.boxes(n int) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('unit_id', (select id from catalog.selling_units where code = 'CLN-BXT-SP'), 'boxes', n, 'contents', jsonb_build_array(
    jsonb_build_object('sku_id', (select id from catalog.skus where code = 'CLN-BXT-WHT-S'), 'qty', 1),
    jsonb_build_object('sku_id', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), 'qty', 2),
    jsonb_build_object('sku_id', (select id from catalog.skus where code = 'CLN-BXT-WHT-L'), 'qty', 1))))
$$;
do $$ begin
  begin perform orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.boxes(1), 'balance'); raise exception 'FAIL: refill during upgrade';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%upgrade order first%', sqlerrm; end;
  begin perform orders.pack_returns('10000000-0000-0000-0000-00000000000f', array['B2CTEST005'], 'replace'); raise exception 'FAIL: return during upgrade';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%upgrade order first%', sqlerrm; end;
  begin perform orders.place_upgrade('10000000-0000-0000-0000-00000000000f', pg_temp.boxes(16)); raise exception 'FAIL: upgrade while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: after the top-up, refill, replace and refund are paused until the upgrade order is placed';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'orders.upgrade' and org_id is null;
set role authenticated;
do $$ declare o uuid; begin
  begin perform orders.place_upgrade('10000000-0000-0000-0000-00000000000f', pg_temp.boxes(10)); raise exception 'FAIL: ₹12,000 upgrade order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%at least 95%% of ₹20,000%', sqlerrm; end;
  begin perform orders.place_upgrade('10000000-0000-0000-0000-00000000000f', pg_temp.boxes(18)); raise exception 'FAIL: ₹21,600 upgrade order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  o := orders.place_upgrade('10000000-0000-0000-0000-00000000000f', pg_temp.boxes(17));
  assert (select kind || ':' || status || ':' || total_mrp_paise from orders.b2b_orders where id = o) = 'upgrade:placed:2040000', 'upgrade order ₹20,400 placed, to the brand';
  assert orders.upgrade_due('10000000-0000-0000-0000-00000000000f') = 0, 'nothing more due';
  assert (orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.boxes(1), 'balance') ->> 'status') = 'placed', 'refill open again';
  raise notice 'ok: the upgrade order must be 95%%–105%% of 2 × the top-up; once placed, refill reopens';
end $$;
reset role;
do $$ begin
  assert (select count(*) from ledger.journal_entries e where e.order_id in (select id from orders.b2b_orders where kind = 'upgrade')) = 0, 'upgrade order posts no money';
  raise notice 'ok: the upgrade order moves no money (goods against the fee)';
end $$;
