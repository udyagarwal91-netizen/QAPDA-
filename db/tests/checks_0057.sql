-- Checks for migration 0057 (decision 0038): ads paused with no charge when the product is taken down; a stopped ad shows
-- until midnight. (Replace refused while leaving: checks_0021.)
reset role;
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
do $$ declare c uuid := gen_random_uuid(); d uuid := gen_random_uuid(); w bigint; lp uuid := (select id from catalog.products where status = 'live' and id not in (select product_id from engage.ad_campaigns where status = 'active') limit 1); begin
  assert lp is not null, 'a live product exists in the fixtures';
  -- A placement for a product that is taken down before tonight's charge.
  insert into catalog.products (id, org_id, ownership, base_code, name, hsn, gst_bps, status)
    values ('57000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000000a', 'brand', 'T57-DOWN', 'Taken down', '6109', 500, 'archived');
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise, created_at)
    values (c, '10000000-0000-0000-0000-00000000000a', '57000000-0000-0000-0000-000000000001', 'both', 3, 20000, now() - interval '1 day');
  w := ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet');
  assert not engage.charge_ad_day(c, engage.today()), 'not charged';
  assert (select status from engage.ad_campaigns where id = c) = 'paused', 'paused';
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet') = w, 'wallet untouched';
  raise notice 'ok: a placement whose product is taken down is paused with nothing charged (decision 0038)';
  -- A placement paid for today, then stopped: still shown until midnight, never charged again.
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise, created_at)
    values (d, (select org_id from catalog.products where id = lp), lp, 'customer', 3, 0, now());
  insert into engage.ad_days (campaign_id, day, paise) values (d, engage.today(), 0);
  update engage.ad_campaigns set status = 'stopped' where id = d;
  assert exists (select 1 from jsonb_array_elements(engage.sponsored('customer')) x where x ->> 'campaign' = d::text), 'still shown today';
  assert not engage.charge_ad_day(d, engage.today() + 1) and not exists (select 1 from engage.ad_days where campaign_id = d and day <> engage.today()), 'never charged again';
  raise notice 'ok: a placement stopped today keeps showing until midnight and is not charged again (decision 0038)';
end $$;
