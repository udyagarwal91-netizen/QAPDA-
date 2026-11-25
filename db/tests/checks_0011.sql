-- Checks for migration 0011: fee tiers, refill-margin rules, MRP approval.
-- Users: a1 brand A owner, f1 franchisee F owner, c1 QAPDA admin, d1 QAPDA ops (from earlier checks).

-- ---------- seed ----------
insert into catalog.products (id, org_id, ownership, base_code, name, hsn, gst_bps, status, category) values
  ('20000000-0000-0000-0000-0000000000a2', '10000000-0000-0000-0000-00000000000a', 'brand', 'CLN-BLT', 'Colin Belt', '4203', 1200, 'draft', 'Accessories');
insert into catalog.skus (id, org_id, product_id, code, colour, size, mrp_paise, brand_rate_paise) values
  ('30000000-0000-0000-0000-0000000000a2', '10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'CLN-BLT-BRN-FS', 'Brown', 'Free', 49900, 20000);

-- ---------- tiers ----------
do $$ begin
  assert (select array_agg(fee_paise order by fee_paise) from franchise.fee_tiers) = array[1000000, 2000000, 5000000, 10000000]::bigint[], 'PRD tiers seeded';
  assert (select bool_and(limit_paise = fee_paise * 2) from franchise.fee_tiers), 'limit is always 2 × fee';
  begin
    update franchise.fee_tiers set fee_paise = fee_paise;  -- harmless, but the limit column itself cannot be written
    update franchise.fee_tiers set limit_paise = 1;
    raise exception 'FAIL: limit was edited';
  exception when generated_always then null;
  end;
  raise notice 'ok: tiers ₹10K/20K/50K/1L with limit exactly 2 × fee';
end $$;

-- ---------- margins: priority retailer > tier > category > brand > global ----------
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);  -- brand owner
do $$ begin
  begin
    perform catalog.set_refill_margin('global', '', 3000, 'brand tries');
    raise exception 'FAIL: a brand changed a margin';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only QAPDA staff change margins';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);  -- QAPDA admin
do $$ declare t uuid := (select id from franchise.fee_tiers where fee_paise = 10000000); r record; begin
  select * into r from catalog.refill_margin('10000000-0000-0000-0000-00000000000f', t, 'Accessories', '10000000-0000-0000-0000-00000000000a');
  assert r.bps = 4000 and r.scope = 'global', 'default 40% global';
  perform catalog.set_refill_margin('brand', '10000000-0000-0000-0000-00000000000a', 3500, 'Colin deal');
  select * into r from catalog.refill_margin('10000000-0000-0000-0000-00000000000f', t, 'Accessories', '10000000-0000-0000-0000-00000000000a');
  assert r.bps = 3500 and r.scope = 'brand', 'brand beats global';
  perform catalog.set_refill_margin('category', ' ACCESSORIES ', 3000, 'Accessories at 30%');
  select * into r from catalog.refill_margin('10000000-0000-0000-0000-00000000000f', t, 'Accessories', '10000000-0000-0000-0000-00000000000a');
  assert r.bps = 3000 and r.scope = 'category', 'category beats brand (decision 0007), any capitalisation';
  perform catalog.set_refill_margin('tier', t::text, 4000, '₹1L tier at 40%');
  select * into r from catalog.refill_margin('10000000-0000-0000-0000-00000000000f', t, 'Accessories', '10000000-0000-0000-0000-00000000000a');
  assert r.bps = 4000 and r.scope = 'tier', 'tier beats category';
  perform catalog.set_refill_margin('retailer', '10000000-0000-0000-0000-00000000000f', 6000, 'Launch offer, QAPDA pays the gap');
  select * into r from catalog.refill_margin('10000000-0000-0000-0000-00000000000f', t, 'Accessories', '10000000-0000-0000-0000-00000000000a');
  assert r.bps = 6000 and r.scope = 'retailer', 'retailer beats everything; above 50% allowed (decision 0007)';
  perform catalog.set_refill_margin('retailer', '10000000-0000-0000-0000-00000000000f', null, 'Launch offer over');
  select * into r from catalog.refill_margin('10000000-0000-0000-0000-00000000000f', t, 'Accessories', '10000000-0000-0000-0000-00000000000a');
  assert r.scope = 'tier', 'removing the retailer override falls back to the tier';
  raise notice 'ok: most specific margin wins: retailer > tier > category > brand > global';
  begin perform catalog.set_refill_margin('global', '', 1900, 'too low'); raise exception 'FAIL: margin below 20%%';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform catalog.set_refill_margin('global', '', null, 'remove'); raise exception 'FAIL: global removed';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform catalog.set_refill_margin('retailer', '10000000-0000-0000-0000-00000000000a', 3000, 'brand as retailer'); raise exception 'FAIL: brand used as retailer';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: margin below 20%%, removing the global margin and wrong targets refused';
end $$;
-- Changes in the future do not affect today; rules are never edited.
reset role;
insert into catalog.rate_rules (scope, bps, starts_at, note) values ('global', 2500, now() + interval '7 days', 'next week');
do $$ begin
  assert (select bps from catalog.refill_margin(null, null, null, null)) = 4000, 'future change not yet in force';
  assert (select bps from catalog.refill_margin(null, null, null, null, now() + interval '8 days')) = 2500, 'in force from its start';
  begin
    update catalog.rate_rules set bps = 4100 where scope = 'global';
    raise exception 'FAIL: a margin rule was edited';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from audit.events where action = 'refill_margin') = 5, 'every margin change audited with old value (5 made; refused ones leave nothing)';
  assert (select before ->> 'bps' from audit.events where action = 'refill_margin' and target like '%retailer%' order by at desc, id desc limit 1) = '6000',
    'audit keeps the old value';
  raise notice 'ok: margins start on a date, are never edited, and every change is logged with the old value';
end $$;

-- Franchisee F sees global/tier/category rules and his own, not brand deals.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from catalog.rate_rules where scope = 'brand') = 0, 'franchisee does not see brand deals';
  assert (select count(*) from catalog.rate_rules where scope = 'retailer') = 2, 'franchisee sees his own override history';
  raise notice 'ok: franchisee sees his own margins, not other parties'' deals';
end $$;

-- ---------- MRP approval ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);  -- brand owner
do $$ begin
  begin
    update catalog.products set status = 'live' where id = '20000000-0000-0000-0000-0000000000a2';
    raise exception 'FAIL: product went live with a pending MRP';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  update catalog.skus set mrp_status = 'approved' where id = '30000000-0000-0000-0000-0000000000a2';
  assert (select mrp_status from catalog.skus where id = '30000000-0000-0000-0000-0000000000a2') = 'pending', 'brand cannot approve its own MRP';
  begin
    perform catalog.decide_mrp('30000000-0000-0000-0000-0000000000a2', 'approved', null, 'self');
    raise exception 'FAIL: brand approved an MRP';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: a brand cannot approve its own MRP or go live before approval';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);  -- QAPDA admin
do $$ begin
  begin
    perform catalog.decide_mrp('30000000-0000-0000-0000-0000000000a2', 'approved', 39900, 'too low');
    raise exception 'FAIL: MRP below 2 × brand rate approved';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform catalog.decide_mrp('30000000-0000-0000-0000-0000000000a2', 'rejected', null, '');
    raise exception 'FAIL: rejected without a reason';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform catalog.decide_mrp('30000000-0000-0000-0000-0000000000a2', 'approved', 44900, 'Market check: similar belts at ₹449');
  assert (select mrp_paise from catalog.skus where id = '30000000-0000-0000-0000-0000000000a2') = 44900, 'QAPDA set a different MRP';
  raise notice 'ok: QAPDA approves at its own MRP; the 50%% brand-rate cap still holds';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
update catalog.products set status = 'live' where id = '20000000-0000-0000-0000-0000000000a2';
-- The brand changes the MRP: back to pending, hidden from franchisees.
update catalog.skus set mrp_paise = 59900 where id = '30000000-0000-0000-0000-0000000000a2';
do $$ begin
  assert (select mrp_status from catalog.skus where id = '30000000-0000-0000-0000-0000000000a2') = 'pending', 'brand MRP change needs approval again';
  raise notice 'ok: a brand changing an approved MRP sends it back for approval';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from catalog.skus where id = '30000000-0000-0000-0000-0000000000a2') = 0, 'franchisee cannot see a SKU with a pending MRP';
  assert (select count(*) from catalog.skus where code = 'CLN-TRK-WHT-M') = 1, 'franchisee still sees approved SKUs';
  raise notice 'ok: franchisees see only SKUs with an approved MRP';
end $$;

-- ---------- tiers by admin ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare t uuid; begin
  t := franchise.add_fee_tier(20000000);
  assert (select limit_paise from franchise.fee_tiers where id = t) = 40000000, '₹2L tier → ₹4L limit';
  begin perform franchise.add_fee_tier(500000); raise exception 'FAIL: tier below ₹10,000';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform franchise.add_fee_tier(20000000); raise exception 'FAIL: duplicate tier';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform franchise.retire_fee_tier(t);
  assert (select retired_at is not null from franchise.fee_tiers where id = t), 'tier retired, not deleted';
  raise notice 'ok: admin adds and retires tiers; limits follow 2 × fee';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform franchise.add_fee_tier(30000000); raise exception 'FAIL: franchisee added a tier';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only QAPDA staff change tiers';
end $$;
reset role;
