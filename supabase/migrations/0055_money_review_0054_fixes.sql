-- 0055 Fixes from the money review of 0054 (docs/reviews/money-review-pr2.md, "Review of 0054"). Additive.
-- MONEY CODE: needs its own short fresh review before merge (CLAUDE.md rule 8). Posts no entry; no new rule.
--
-- Q1 (pre-existing since 0050): with the switch engage.ads turned OFF, sponsored() shows nothing, but the 00:20 job
--     kept charging ₹200 a day for every running placement — a day not shown, the same harm as 0054 P1. The job now
--     charges nothing while the switch is off (the placement stays running and unbilled; it resumes when the switch is
--     back on, and no bought day is used up meanwhile).
-- Q2 (0052/0054): bill_ads(<another date>) could still END a placement: for a placement whose bought days are all
--     paid (the last one today), a staff run for a past or future date found "no day charged for that date" and set it
--     ended, so it vanished for the rest of a day already paid. Only today can be charged (0054), so the job now does
--     nothing at all for any other date.

create or replace function engage.bill_ads(d date default engage.today()) returns integer
language plpgsql security definer set search_path = '' as $$
declare a record; n int := 0;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run this'; end if;
  if d is distinct from engage.today() then return 0; end if;                                                      -- Q2
  if not coalesce((select enabled from config.feature_switches where key = 'engage.ads' and org_id is null), false) then return 0; end if;  -- Q1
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

-- create or replace keeps the grants; restated so the file reads on its own.
revoke execute on function engage.bill_ads(date) from public;
grant execute on function engage.bill_ads(date) to authenticated, service_role;
