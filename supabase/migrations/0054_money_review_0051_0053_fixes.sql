-- 0054 Fixes from the money review of 0051 / 0052 / 0053 (docs/reviews/money-review-pr2.md, "Review of 0051 / 0052 / 0053").
-- Additive. MONEY CODE: needs its own short fresh review before merge (CLAUDE.md rule 8). Posts no entry.
--
-- M1 (0051, L1 not fully closed): a Refund (exit) box that is only PACKED already released the unspent Replace credit.
--     A due recovered while the box sat packed took that fee; when the shop then cancelled the box the credit was
--     reserved again, but the fee was gone, so the replacement came back as a due at day 30 (K1 again). A box can be
--     cancelled only while it is packed (orders.cancel_return), so the shop now counts as leaving once an exit box has
--     been SENT (or inspected), or the shop has exited. The exit refund is paid at inspection, after sending, so it is
--     unchanged.
-- P1 (0052): bill_ads(<past date>) charged a day the placement was never shown (sponsored() shows only a placement
--     paid for today), and used up one of the days bought. Only today can be charged now; the 00:20 job and start_ad
--     always charge today.

create or replace function orders.shop_exiting(shop uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from orders.returns where org_id = shop and purpose = 'exit' and status in ('sent', 'inspected'))
      or coalesce((select status from identity.organisations where id = shop) = 'exited', false)
$$;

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
  begin
    perform engage.spend(a.org_id, a.day_rate_paise, 'ads', 'ad:' || c || ':' || d, 'Sponsored placement ' || to_char(d, 'DD Mon'));
  exception when raise_exception then
    update engage.ad_campaigns set status = 'paused', note = 'Paused: wallet too low on ' || to_char(d, 'DD Mon YYYY') where id = c;
    return false;
  end;
  insert into engage.ad_days (campaign_id, day, paise) values (c, d, a.day_rate_paise);
  return true;
end $$;

-- create or replace keeps each function's grants; restated so the file reads on its own.
revoke execute on function orders.shop_exiting(uuid), engage.charge_ad_day(uuid, date) from public;
grant execute on function orders.shop_exiting(uuid), engage.charge_ad_day(uuid, date) to service_role;
