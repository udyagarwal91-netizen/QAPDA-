-- Checks for migration 0055 (money review of 0054): Q1 (switch off → no charge) and Q2 (another date → nothing ended).
reset role;
select set_config('request.jwt.claim.sub', '', false);
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
do $$ declare c uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); w bigint; o uuid := '10000000-0000-0000-0000-00000000000a'; begin
  update engage.ad_campaigns set status = 'ended' where product_id = '20000000-0000-0000-0000-0000000000a2' and status = 'active';
  perform ledger.post_entry('wallet_recharge', 'checks0055:' || gen_random_uuid(), now(), null, 'checks 0055', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', o, 'account', 'wallet', 'side', 'credit', 'paise', 100000)));
  -- Q1: a 5-day placement started yesterday; QAPDA switches ads off before the 00:20 job.
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise, created_at)
    values (c, o, '20000000-0000-0000-0000-0000000000a2', 'both', 5, 20000, now() - interval '1 day');
  insert into engage.ad_days (campaign_id, day, paise) values (c, engage.today() - 1, 20000);   -- yesterday (test row)
  update config.feature_switches set enabled = false where key = 'engage.ads' and org_id is null;
  w := ledger.balance(o, 'wallet');
  assert engage.bill_ads() = 0, 'Q1: job charges nothing while ads are switched off';
  assert ledger.balance(o, 'wallet') = w, 'Q1: wallet unchanged';
  assert (select status from engage.ad_campaigns where id = c) = 'active'
     and (select count(*) from engage.ad_days where campaign_id = c) = 1, 'Q1: still running, no bought day used up';
  update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
  assert engage.bill_ads() = 1, 'switch back on: today is charged';
  assert ledger.balance(o, 'wallet') = w - 20000, 'one day taken';
  update engage.ad_campaigns set status = 'ended' where id = c;
  -- Q2: a 2-day placement paid for yesterday and today; staff run the job for another date.
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise, created_at)
    values (c2, o, '20000000-0000-0000-0000-0000000000a2', 'both', 2, 20000, now() - interval '1 day');
  insert into engage.ad_days (campaign_id, day, paise) values (c2, engage.today() - 1, 20000), (c2, engage.today(), 20000);
  assert engage.bill_ads(engage.today() - 3) = 0 and engage.bill_ads(engage.today() + 1) = 0, 'other dates do nothing';
  assert (select status from engage.ad_campaigns where id = c2) = 'active', 'Q2: a placement paid for today is not ended by a run for another date';
  assert engage.sponsored('customer') @> jsonb_build_array(jsonb_build_object('campaign', c2, 'product_id', '20000000-0000-0000-0000-0000000000a2')), 'Q2: still shown today';
  perform engage.bill_ads();
  assert (select status from engage.ad_campaigns where id = c2) = 'active', 'today paid: not ended today';
  update engage.ad_campaigns set status = 'ended' where id = c2;
  raise notice 'ok: no charge while ads are off (Q1); a run for another date changes nothing (Q2)';
end $$;
