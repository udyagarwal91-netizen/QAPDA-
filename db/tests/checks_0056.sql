-- Checks for migration 0056 (money review of 0055): R1 — a brand switched on alone cannot buy a placement while ads are
-- off for everyone (customers would see nothing). With ads on for everyone it still can.
reset role;
select set_config('request.jwt.claim.sub', '', false);
update engage.ad_campaigns set status = 'ended' where product_id = '20000000-0000-0000-0000-0000000000a2' and status = 'active';
update config.feature_switches set enabled = false where key = 'engage.ads' and org_id is null;
insert into config.feature_switches (key, org_id, enabled, note)
  values ('engage.ads', '10000000-0000-0000-0000-00000000000a', true, 'checks 0056: this brand only');
do $$ begin
  perform ledger.post_entry('wallet_recharge', 'checks0056:' || gen_random_uuid(), now(), null, 'checks 0056', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'account', 'wallet', 'side', 'credit', 'paise', 100000)));
  perform set_config('qapda.w56', ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet')::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  begin
    perform engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'customer', 5);
    raise exception 'FAIL: R1 a brand switched on alone bought a placement customers cannot see';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ begin
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet') = current_setting('qapda.w56')::bigint, 'R1: wallet unchanged';
  assert not exists (select 1 from engage.ad_campaigns where product_id = '20000000-0000-0000-0000-0000000000a2' and status = 'active'), 'R1: no placement';
end $$;
delete from config.feature_switches where key = 'engage.ads' and org_id = '10000000-0000-0000-0000-00000000000a';
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare r jsonb; begin
  r := engage.start_ad('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-0000000000a2', 'customer', 2);
  perform set_config('qapda.ad56', r ->> 'campaign', false);
  perform set_config('qapda.rate56', r ->> 'day_rate_paise', false);
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ begin
  assert ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet') = current_setting('qapda.w56')::bigint - current_setting('qapda.rate56')::bigint, 'ads on: day 1 charged once';
end $$;
update engage.ad_campaigns set status = 'ended' where id = current_setting('qapda.ad56')::uuid;
do $$ begin raise notice 'ok: a brand switched on alone cannot buy a placement while ads are off for everyone (R1)'; end $$;
