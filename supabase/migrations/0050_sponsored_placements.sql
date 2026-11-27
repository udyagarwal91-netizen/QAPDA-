-- 0050 Sponsored placements (PRD 14.4: "In-app ads — sponsored placement of brand products in the Retailer Store OS and
-- Customer App — per campaign / per impression"). Decision 0036. Additive.
-- MONEY CODE: charges the brand wallet through the reviewed engage.spend ('ads' → wallet_usage, credit qapda_ads).
-- Needs a fresh review before merge (CLAUDE.md rule 8).
--
-- Charged per campaign-day (a flat daily rate from the rate card, locked when the campaign starts), not per impression:
-- views come from public pages and could be inflated by anyone, so they are counted for the brand's report only.
-- Each day is charged once (key ad:<campaign>:<date>); a day the wallet cannot pay pauses the campaign — nothing is owed.

-- Rate card: new keys appear with their defaults even when a stored card predates them.
create or replace function engage.rates() returns jsonb
language sql stable security definer set search_path = '' as $$
  select '{"ai_description": 500, "ai_attributes": 300, "ai_model_image": 2000, "ai_background": 1000, "whatsapp_message": 50,
           "ad_day": 20000, "low_balance_paise": 20000}'::jsonb
         || coalesce((select value from config.settings where key = 'credit_rates'), '{}'::jsonb)
$$;
create or replace function engage.set_rates(r jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff set the rate card'; end if;
  for k in select jsonb_object_keys(r) loop
    if k not in ('ai_description', 'ai_attributes', 'ai_model_image', 'ai_background', 'whatsapp_message', 'ad_day', 'low_balance_paise') or (r ->> k) !~ '^[0-9]{1,7}$' then
      raise exception 'Unknown rate or bad amount: %', k;
    end if;
  end loop;
  insert into config.settings (key, value, updated_by) values ('credit_rates', engage.rates() || r, auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  perform identity.audit(null, 'setting_change', 'config.settings:credit_rates', null, r);
end $$;

create table engage.ad_campaigns (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null references identity.organisations(id),     -- the brand
  product_id     uuid not null references catalog.products(id),
  placement      text not null check (placement in ('customer', 'shop', 'both')),
  days           integer not null check (days between 1 and 60),
  day_rate_paise bigint not null check (day_rate_paise >= 0),             -- locked when started
  status         text not null default 'active' check (status in ('active', 'paused', 'ended', 'stopped')),
  impressions    bigint not null default 0,
  note           text,
  created_by     uuid, created_at timestamptz not null default now()
);
create table engage.ad_days (
  campaign_id uuid not null references engage.ad_campaigns(id),
  day         date not null,
  paise       bigint not null,
  primary key (campaign_id, day)
);
alter table engage.ad_campaigns enable row level security;
alter table engage.ad_days enable row level security;
create policy ad_campaigns_visible on engage.ad_campaigns for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy ad_days_visible on engage.ad_days for select to authenticated
  using (identity.is_qapda_staff() or exists (select 1 from engage.ad_campaigns c where c.id = campaign_id and c.org_id = any (identity.my_org_ids())));
grant select on engage.ad_campaigns, engage.ad_days to authenticated;
grant all on engage.ad_campaigns, engage.ad_days to service_role;

create or replace function engage.today() returns date
language sql stable set search_path = '' as $$ select (now() at time zone 'Asia/Kolkata')::date $$;

-- Charge one day (internal). Returns false if the wallet could not pay (the campaign is then paused).
create or replace function engage.charge_ad_day(c uuid, d date) returns boolean
language plpgsql security definer set search_path = '' as $$
declare a engage.ad_campaigns;
begin
  select * into a from engage.ad_campaigns where id = c for update;
  if exists (select 1 from engage.ad_days where campaign_id = c and day = d) then return true; end if;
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
  if exists (select 1 from engage.ad_campaigns where product_id = product and status = 'active') then raise exception 'This product already has a running placement'; end if;
  insert into engage.ad_campaigns (org_id, product_id, placement, days, day_rate_paise, created_by) values (org, product, placement, days, rate, auth.uid()) returning id into c;
  if not engage.charge_ad_day(c, engage.today()) then
    raise exception 'Not enough credits for the first day (%) — recharge first', '₹' || to_char(rate / 100.0, 'FM99,99,990.00');
  end if;
  perform identity.audit(org, 'ad_started', 'engage.ad_campaigns:' || c, null, jsonb_build_object('product', product, 'days', days, 'day_rate_paise', rate));
  return jsonb_build_object('campaign', c, 'day_rate_paise', rate, 'days', days);
end $$;

-- Stop: no charge for the days not yet started (today's charge stays — it is already running).
create or replace function engage.stop_ad(campaign uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare a engage.ad_campaigns;
begin
  select * into a from engage.ad_campaigns where id = campaign for update;
  if a.id is null or not (identity.is_qapda_staff() or identity.can_act(a.org_id, array['brand_owner'])) then raise exception 'Campaign not found'; end if;
  if a.status not in ('active', 'paused') then raise exception 'This campaign has %', a.status; end if;
  update engage.ad_campaigns set status = 'stopped' where id = campaign;
  perform identity.audit(a.org_id, 'ad_stopped', 'engage.ad_campaigns:' || campaign, null, null);
end $$;

-- Daily job (00:20 IST): charge today for every running campaign that still has days left; end finished ones.
create or replace function engage.bill_ads(d date default engage.today()) returns integer
language plpgsql security definer set search_path = '' as $$
declare a record; n int := 0;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run this'; end if;
  for a in select c.id, c.days, (select count(*) from engage.ad_days x where x.campaign_id = c.id) billed
             from engage.ad_campaigns c where c.status = 'active' loop
    if a.billed >= a.days then
      if not exists (select 1 from engage.ad_days where campaign_id = a.id and day = d) then update engage.ad_campaigns set status = 'ended' where id = a.id; end if;
    elsif not exists (select 1 from engage.ad_days where campaign_id = a.id and day = d) and engage.charge_ad_day(a.id, d) then n := n + 1;
    end if;
  end loop;
  return n;
end $$;

-- What is sponsored right now (paid for today), for the customer app or the Store OS catalogue.
create or replace function engage.sponsored(place text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('campaign', c.id, 'product_id', c.product_id) order by c.created_at), '[]'::jsonb)
    from engage.ad_campaigns c
   where c.status = 'active' and (c.placement = place or c.placement = 'both') and config.switch_on('engage.ads')
     and exists (select 1 from engage.ad_days x where x.campaign_id = c.id and x.day = engage.today())
$$;

-- Views are counted for the brand's report (never charged).
create or replace function engage.count_views(campaigns uuid[]) returns void
language sql security definer set search_path = '' as $$
  update engage.ad_campaigns set impressions = impressions + 1
   where id = any (campaigns[1:20]) and status = 'active'
$$;

revoke execute on function engage.charge_ad_day(uuid, date), engage.today(), engage.start_ad(uuid, uuid, text, int), engage.stop_ad(uuid),
  engage.bill_ads(date), engage.sponsored(text), engage.count_views(uuid[]) from public;
grant execute on function engage.start_ad(uuid, uuid, text, int), engage.stop_ad(uuid), engage.bill_ads(date) to authenticated;
grant execute on function engage.sponsored(text), engage.count_views(uuid[]) to anon, authenticated;
grant execute on all functions in schema engage to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('engage.ads', null, false, 'Brand Panel: sponsored placements in the customer app and Store OS, charged per day from the wallet');

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('qapda-ads-bill', '50 18 * * *', 'select engage.bill_ads()');   -- 00:20 IST
  end if;
exception when others then raise notice 'Scheduler not set up here: %', sqlerrm;
end $$;
