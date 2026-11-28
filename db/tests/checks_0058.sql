-- Checks for migration 0058 (money review of 0057): S1 — stop then start the same product on the same day does not
-- charge today twice. Tomorrow it can start again.
reset role;
select set_config('request.jwt.claim.sub', '', false);
update engage.ad_campaigns set status = 'ended' where product_id = '20000000-0000-0000-0000-0000000000a2' and status in ('active', 'paused', 'stopped');
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
do $$ begin
  perform ledger.post_entry('wallet_recharge', 'checks0058:' || gen_random_uuid(), now(), null, 'checks 0058', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'account', 'wallet', 'side', 'credit', 'paise', 100000)));
  perform set_config('qapda.w58', ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet')::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare r jsonb; begin
  r := engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'customer', 3);
  perform set_config('qapda.ad58', r ->> 'campaign', false);
  perform set_config('qapda.rate58', r ->> 'day_rate_paise', false);
  perform engage.stop_ad((r ->> 'campaign')::uuid);
  begin
    perform engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'customer', 3);
    raise exception 'FAIL: S1 stop and start on one day charged today twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%already shown until midnight%', sqlerrm; end;
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ begin
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet') = current_setting('qapda.w58')::bigint - current_setting('qapda.rate58')::bigint, 'S1: today charged once';
  assert (select count(*) from jsonb_array_elements(engage.sponsored('customer')) x where x ->> 'product_id' = '20000000-0000-0000-0000-0000000000a2') = 1, 'S1: listed once';
end $$;
-- Tomorrow (the stopped day is no longer today): a new placement can start.
update engage.ad_days set day = day - 1 where campaign_id = current_setting('qapda.ad58')::uuid;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare r jsonb; begin
  r := engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'customer', 1);
  perform set_config('qapda.ad58b', r ->> 'campaign', false);
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
update engage.ad_campaigns set status = 'ended' where id = current_setting('qapda.ad58b')::uuid;
do $$ begin raise notice 'ok: a product stopped today cannot be bought again until tomorrow; today is charged once (S1)'; end $$;
