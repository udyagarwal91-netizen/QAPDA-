-- 0057 Param's answers of 28 Nov 2026 (decision 0038). Additive. MONEY CODE: needs a fresh review before merge (rule 8).
--  1. (money review L2) Once a shop's Refund box is on its way (sent or received) or the shop has exited, it can no
--     longer place Replace orders — unused Replace credit is lost on exit (decision 0034 §3).
--  2. (ads N1) A sponsored placement whose product is no longer live is paused that night with nothing charged, the same
--     as a short wallet. It is not shown meanwhile.
--  3. (ads N2) A placement the brand stops keeps showing until midnight IST: today is already paid (decision 0036 §3).
--     It is not charged again.

create or replace function orders.place_replace(franchisee uuid, lines jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare credit bigint; r jsonb; ord uuid; total bigint;
begin
  if not config.switch_on('orders.returns') then raise exception 'Returns are not open yet'; end if;
  if orders.upgrade_due(franchisee) > 0 then raise exception 'Place your upgrade order first — replace is paused until then'; end if;
  if orders.shop_exiting(franchisee) then raise exception 'Your Refund box is on its way — you are leaving QAPDA, so Replace is closed'; end if;
  credit := orders.replace_credit(franchisee);
  if credit <= 0 then raise exception 'No replace credit — send slow pieces back first'; end if;
  r := orders.place_refill_like(franchisee, lines, 'replace');
  ord := (r ->> 'order')::uuid; total := (r ->> 'total_mrp_paise')::bigint;
  if total > credit then
    raise exception 'This replace order is % at MRP; your replace credit is %', '₹' || to_char(total / 100.0, 'FM99,99,99,990.00'), '₹' || to_char(credit / 100.0, 'FM99,99,99,990.00');
  end if;
  return ord;
end $$;

create or replace function engage.charge_ad_day(c uuid, d date) returns boolean
language plpgsql security definer set search_path = '' as $$
declare a engage.ad_campaigns;
begin
  select * into a from engage.ad_campaigns where id = c for update;
  if a.id is null then return false; end if;
  if exists (select 1 from engage.ad_days where campaign_id = c and day = d) then return true; end if;
  if a.status <> 'active' then return false; end if;                                                   -- 0052 B2
  if (select count(*) from engage.ad_days where campaign_id = c) >= a.days then return false; end if;  -- 0052 B2
  if d is null or d <> engage.today() or d < (a.created_at at time zone 'Asia/Kolkata')::date then return false; end if;  -- P1: today only
  -- Param (N1): a product taken down is not advertised and not charged.
  if not exists (select 1 from catalog.products where id = a.product_id and status = 'live') then
    update engage.ad_campaigns set status = 'paused', note = 'Paused: product not live on ' || to_char(d, 'DD Mon YYYY') where id = c;
    return false;
  end if;
  begin
    perform engage.spend(a.org_id, a.day_rate_paise, 'ads', 'ad:' || c || ':' || d, 'Sponsored placement ' || to_char(d, 'DD Mon'));
  exception when raise_exception then
    update engage.ad_campaigns set status = 'paused', note = 'Paused: wallet too low on ' || to_char(d, 'DD Mon YYYY') where id = c;
    return false;
  end;
  insert into engage.ad_days (campaign_id, day, paise) values (c, d, a.day_rate_paise);
  return true;
end $$;

-- Shown today: paid for today, product live; a placement stopped today stays until midnight (Param, N2).
create or replace function engage.sponsored(place text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('campaign', c.id, 'product_id', c.product_id) order by c.created_at), '[]'::jsonb)
    from engage.ad_campaigns c
   where c.status in ('active', 'stopped') and (c.placement = place or c.placement = 'both') and config.switch_on('engage.ads')
     and exists (select 1 from engage.ad_days x where x.campaign_id = c.id and x.day = engage.today())
     and exists (select 1 from catalog.products p where p.id = c.product_id and p.status = 'live')
$$;
