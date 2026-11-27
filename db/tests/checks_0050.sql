-- Checks for migration 0050: sponsored placements charged per day from the wallet.
reset role;
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
create temp table t50 as select '20000000-0000-0000-0000-00000000000a'::uuid prod;
grant select on t50 to authenticated;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare w0 bigint := (engage.wallet('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint; r jsonb; rate bigint := (engage.rates() ->> 'ad_day')::bigint; begin
  begin perform engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000b', 'both', 3); raise exception 'FAIL: another brand''s product';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := engage.start_ad('10000000-0000-0000-0000-00000000000a', (select prod from t50), 'both', 3);
  perform set_config('qapda.ad50', r ->> 'campaign', false);
  assert (engage.wallet('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint = w0 - rate, 'first day charged';
  assert jsonb_array_length(engage.sponsored('customer')) >= 1, 'shown to customers today';
end $$;
do $$ begin
  begin perform engage.start_ad('10000000-0000-0000-0000-00000000000a', (select prod from t50), 'shop', 2); raise exception 'FAIL: two placements for one product';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: a brand starts a sponsored placement; day 1 is charged at once; one placement per product';
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ declare c uuid := current_setting('qapda.ad50')::uuid; begin
  -- Only days from the start day up to today can be charged (0052), so move this campaign's start two days back
  -- (today stays charged; the two earlier days are charged by the job).
  update engage.ad_campaigns set created_at = created_at - interval '2 days' where id = c;
  assert engage.bill_ads(engage.today()) = 0, 'today already charged — not twice';
  assert engage.bill_ads(engage.today() - 1) >= 1, 'another day charged';
  assert engage.bill_ads(engage.today() - 1) = 0, 'that day not twice';
  perform engage.bill_ads(engage.today() - 2);
  perform engage.bill_ads(engage.today() + 1);
  assert (select count(*) from ledger.journal_entries where idempotency_key like 'ad:' || c || ':%') = 3, 'exactly 3 days paid in the ledger';
  assert (select status from engage.ad_campaigns where id = c) = 'ended', 'ended after 3 days';
  assert (select count(*) from engage.ad_days where campaign_id = c) = 3, 'exactly 3 days charged';
  raise notice 'ok: each day is charged once; the campaign ends after its days';
end $$;
-- Views are counted, never charged; anon can count and see, not start.
set role anon;
do $$ begin
  perform engage.count_views(array[current_setting('qapda.ad50')::uuid]);
  perform engage.sponsored('shop');
  begin perform engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'both', 1); raise exception 'FAIL: anon started an ad';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: the public can see sponsored items and count views, not start ads';
end $$;
reset role;
-- A wallet that cannot pay pauses the campaign; nothing is owed.
do $$ declare c uuid := gen_random_uuid(); b bigint; begin
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise) values (c, '10000000-0000-0000-0000-00000000000b', '20000000-0000-0000-0000-00000000000b', 'both', 5, 999999999);
  b := ledger.balance('10000000-0000-0000-0000-00000000000b', 'wallet');
  perform engage.bill_ads(engage.today());
  assert (select status from engage.ad_campaigns where id = c) = 'paused', 'paused';
  assert ledger.balance('10000000-0000-0000-0000-00000000000b', 'wallet') = b, 'nothing charged';
  raise notice 'ok: a campaign the wallet cannot pay is paused, nothing is owed';
end $$;
