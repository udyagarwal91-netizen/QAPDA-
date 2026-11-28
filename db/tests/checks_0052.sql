-- Checks for migration 0052: fixes from the money review of 0050 (sponsored placements).
-- The two-session races (two starts at once, stop during the job, two job runs at once) are in
-- docs/reviews/money-review-pr2.md ("Review of 0050"); here the guards they rely on are checked one by one.
reset role;
select set_config('request.jwt.claim.sub', '', false);
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
do $$ declare c uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); o uuid := '10000000-0000-0000-0000-00000000000a'; w bigint; begin
  update engage.ad_campaigns set status = 'ended' where status in ('active', 'paused');
  perform ledger.post_entry('wallet_recharge', 'checks0052:' || gen_random_uuid(), now(), null, 'checks 0052', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', o, 'account', 'wallet', 'side', 'credit', 'paise', 100000)));
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise) values (c, o, '20000000-0000-0000-0000-00000000000a', 'both', 2, 20000);
  -- B1: the database refuses a second running placement for one product.
  begin
    insert into engage.ad_campaigns (org_id, product_id, placement, days, day_rate_paise) values (o, '20000000-0000-0000-0000-00000000000a', 'shop', 2, 20000);
    raise exception 'FAIL: two running placements for one product';
  exception when unique_violation then null; end;
  -- B3: no date before the start day, none after today.
  w := ledger.balance(o, 'wallet');
  assert not engage.charge_ad_day(c, engage.today() - 1), 'day before the start not charged';
  assert not engage.charge_ad_day(c, engage.today() + 1), 'future day not charged';
  assert ledger.balance(o, 'wallet') = w, 'nothing taken for those dates';
  assert (select status from engage.ad_campaigns where id = c) = 'active', 'refused dates do not pause';
  -- B2: never more days than bought, even if called directly for a day not yet charged.
  update engage.ad_campaigns set created_at = created_at - interval '3 days' where id = c;
  insert into engage.ad_days (campaign_id, day, paise) values (c, engage.today() - 2, 20000), (c, engage.today() - 1, 20000);   -- two earlier nights (test rows)
  w := ledger.balance(o, 'wallet');
  assert not engage.charge_ad_day(c, engage.today()), 'third day of a 2-day placement not charged';
  assert ledger.balance(o, 'wallet') = w and (select count(*) from engage.ad_days where campaign_id = c) = 2, 'exactly the days bought';
  -- B2: a stopped placement is never charged again.
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise, status) values (c2, o, '20000000-0000-0000-0000-0000000000a2', 'both', 5, 20000, 'stopped');
  w := ledger.balance(o, 'wallet');
  assert not engage.charge_ad_day(c2, engage.today()) and ledger.balance(o, 'wallet') = w, 'stopped placement not charged';
  update engage.ad_campaigns set status = 'ended' where id = c;
  raise notice 'ok: one running placement per product; only bought days, from the start day to today, of a running placement are charged';
end $$;
-- L1: QAPDA staff can run the daily job without a date; views still counted.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  perform engage.bill_ads();
  raise notice 'ok: staff run the daily ad job without giving a date';
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ declare c uuid := gen_random_uuid(); begin
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise) values (c, '10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'both', 1, 0);
  set local role anon;
  perform engage.count_views(array[c]);
  reset role;
  assert (select impressions from engage.ad_campaigns where id = c) = 1, 'view counted';
  update engage.ad_campaigns set status = 'ended' where id = c;
  raise notice 'ok: views are still counted';
end $$;
