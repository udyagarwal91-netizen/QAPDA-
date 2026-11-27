-- 0052 Fixes from the money review of 0050 (sponsored placements). Additive; no rule changes (decision 0036 stands).
-- MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8).
--
-- B1  two start_ad calls for one product at the same moment both went through (two placements, double charge every day):
--     start_ad now takes a per-product lock, and the database refuses a second running placement for one product.
-- B2  a placement the brand stopped while the 00:20 job was running was still charged for the new day; and two job runs
--     for different dates at once could charge more days than were bought. charge_ad_day re-checks, under the campaign's
--     lock, that the campaign is still running and still has days left.
-- B3  bill_ads(<date>) could charge a date before the placement started, or a future date (paid for a day the brand could
--     still stop before it starts). Only a date from the start day up to today can be charged.
-- S1  public view counting (count_views) waited behind the billing job's locks and could deadlock with it (aborting the
--     whole night's billing). It now skips a placement that is busy (that one view is not counted).
-- L1  staff could not run bill_ads() without a date (no permission on engage.today()).
-- Lock order everywhere: product lock (start_ad only) → campaign row → wallet lock (engage.spend). Nothing takes the
-- wallet lock first and then a campaign or product lock.

create unique index if not exists ad_campaigns_one_running on engage.ad_campaigns (product_id) where status = 'active';

-- Charge one day (internal). Returns false if the day was not charged (not running, no days left, date outside the
-- placement's run, or the wallet could not pay — only the last one pauses the campaign).
create or replace function engage.charge_ad_day(c uuid, d date) returns boolean
language plpgsql security definer set search_path = '' as $$
declare a engage.ad_campaigns;
begin
  select * into a from engage.ad_campaigns where id = c for update;
  if a.id is null then return false; end if;
  if exists (select 1 from engage.ad_days where campaign_id = c and day = d) then return true; end if;
  if a.status <> 'active' then return false; end if;                                                   -- B2: stopped / paused / ended meanwhile
  if (select count(*) from engage.ad_days where campaign_id = c) >= a.days then return false; end if;  -- B2: never more days than bought
  if d is null or d < (a.created_at at time zone 'Asia/Kolkata')::date or d > engage.today() then return false; end if;  -- B3
  begin
    perform engage.spend(a.org_id, a.day_rate_paise, 'ads', 'ad:' || c || ':' || d, 'Sponsored placement ' || to_char(d, 'DD Mon'));
  exception when raise_exception then
    update engage.ad_campaigns set status = 'paused', note = 'Paused: wallet too low on ' || to_char(d, 'DD Mon YYYY') where id = c;
    return false;
  end;
  insert into engage.ad_days (campaign_id, day, paise) values (c, d, a.day_rate_paise);
  return true;
end $$;

create or replace function engage.start_ad(org uuid, product uuid, placement text, days int) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare c uuid; rate bigint := (engage.rates() ->> 'ad_day')::bigint;
begin
  if not config.switch_on('engage.ads') then raise exception 'Sponsored placements are not open yet'; end if;
  if not identity.can_act(org, array['brand_owner']) then raise exception 'Only the brand owner can start a paid placement'; end if;
  if not exists (select 1 from catalog.products where id = product and org_id = org and status = 'live') then raise exception 'Choose one of your live products'; end if;
  if placement not in ('customer', 'shop', 'both') then raise exception 'Choose where to show it'; end if;
  if days is null or days not between 1 and 60 then raise exception 'Run it for 1 to 60 days'; end if;
  perform pg_advisory_xact_lock(hashtext('ad-product:' || product));                                   -- B1: one start at a time per product
  if exists (select 1 from engage.ad_campaigns where product_id = product and status = 'active') then raise exception 'This product already has a running placement'; end if;
  insert into engage.ad_campaigns (org_id, product_id, placement, days, day_rate_paise, created_by) values (org, product, placement, days, rate, auth.uid()) returning id into c;
  if not engage.charge_ad_day(c, engage.today()) then
    raise exception 'Not enough credits for the first day (%) — recharge first', '₹' || to_char(rate / 100.0, 'FM99,99,990.00');
  end if;
  perform identity.audit(org, 'ad_started', 'engage.ad_campaigns:' || c, null, jsonb_build_object('product', product, 'days', days, 'day_rate_paise', rate));
  return jsonb_build_object('campaign', c, 'day_rate_paise', rate, 'days', days);
end $$;

-- Daily job (00:20 IST): campaigns in a fixed order (two runs at once wait for each other instead of deadlocking).
create or replace function engage.bill_ads(d date default engage.today()) returns integer
language plpgsql security definer set search_path = '' as $$
declare a record; n int := 0;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run this'; end if;
  for a in select c.id, c.days, (select count(*) from engage.ad_days x where x.campaign_id = c.id) billed
             from engage.ad_campaigns c where c.status = 'active' order by c.id loop
    if a.billed >= a.days then
      if not exists (select 1 from engage.ad_days where campaign_id = a.id and day = d) then
        update engage.ad_campaigns set status = 'ended' where id = a.id and status = 'active';
      end if;
    elsif not exists (select 1 from engage.ad_days where campaign_id = a.id and day = d) and engage.charge_ad_day(a.id, d) then n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- Views are counted for the brand's report (never charged). A placement busy being billed or stopped is skipped,
-- so the public never waits on (or deadlocks with) money work.
create or replace function engage.count_views(campaigns uuid[]) returns void
language sql security definer set search_path = '' as $$
  update engage.ad_campaigns set impressions = impressions + 1
   where id in (select id from engage.ad_campaigns where id = any (campaigns[1:20]) and status = 'active' for update skip locked)
$$;

grant execute on function engage.today() to authenticated;   -- L1: needed for bill_ads()'s default date; returns only today's date
