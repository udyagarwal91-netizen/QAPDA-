-- 0058 Money review of 0057 (S1). Additive. MONEY CODE: needs a fresh review before merge (rule 8).
--  S1. Since 0057 a placement the brand stops keeps showing until midnight (decision 0038 §3). start_ad still looked
--      only for an 'active' placement, so a brand could stop and start the same product on the same day: today was
--      charged twice (₹400 for one day) and the product was listed twice. start_ad now also refuses while a stopped
--      placement for that product is paid for today. No money moves; the brand can start again from tomorrow.
--  Body is 0056's start_ad with one added check, under the same per-product lock (no new lock).

create or replace function engage.start_ad(org uuid, product uuid, placement text, days int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c uuid; rate bigint := (engage.rates() ->> 'ad_day')::bigint;
begin
  if not config.switch_on('engage.ads')
     or not coalesce((select enabled from config.feature_switches where key = 'engage.ads' and org_id is null), false)  -- R1
  then raise exception 'Sponsored placements are not open yet'; end if;
  if not identity.can_act(org, array['brand_owner']) then raise exception 'Only the brand owner can start a paid placement'; end if;
  if not exists (select 1 from catalog.products where id = product and org_id = org and status = 'live') then raise exception 'Choose one of your live products'; end if;
  if placement not in ('customer', 'shop', 'both') then raise exception 'Choose where to show it'; end if;
  if days is null or days not between 1 and 60 then raise exception 'Run it for 1 to 60 days'; end if;
  perform pg_advisory_xact_lock(hashtext('ad-product:' || product));                                   -- 0052 B1
  if exists (select 1 from engage.ad_campaigns where product_id = product and status = 'active') then raise exception 'This product already has a running placement'; end if;
  if exists (select 1 from engage.ad_campaigns a join engage.ad_days x on x.campaign_id = a.id and x.day = engage.today()
              where a.product_id = product and a.status = 'stopped') then                                -- 0058 S1
    raise exception 'This product is already shown until midnight (today is paid) — start the new placement tomorrow';
  end if;
  insert into engage.ad_campaigns (org_id, product_id, placement, days, day_rate_paise, created_by) values (org, product, placement, days, rate, auth.uid()) returning id into c;
  if not engage.charge_ad_day(c, engage.today()) then
    raise exception 'Not enough credits for the first day (%) — recharge first', '₹' || to_char(rate / 100.0, 'FM99,99,990.00');
  end if;
  perform identity.audit(org, 'ad_started', 'engage.ad_campaigns:' || c, null, jsonb_build_object('product', product, 'days', days, 'day_rate_paise', rate));
  return jsonb_build_object('campaign', c, 'day_rate_paise', rate, 'days', days);
end $$;

-- create or replace keeps the grants; restated so the file reads on its own.
revoke execute on function engage.start_ad(uuid, uuid, text, int) from public;
grant execute on function engage.start_ad(uuid, uuid, text, int) to authenticated, service_role;
