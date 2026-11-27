-- 0051 Fixes from the money review of 0049 (docs/reviews/money-review-pr2.md, "Review of 0049", findings L1 and L3).
-- Additive. MONEY CODE: needs its own short fresh review before merge (CLAUDE.md rule 8). Posts no entry.
--
-- L1: a Refund (exit) box that was packed and then cancelled still counted as "the shop is leaving", so the unspent
--     Replace credit was released for good; a due recovery could take it and the replacement came back as a due at
--     day 30 (K1 again). Now a cancelled exit return does not count.
-- (L2 — Replace orders placed after an exit has started — is open for Param; no change here.)
-- L3: Replace credit is spent in MRP, but 0049 counted what is left in brand cost. When a replacement had a lower brand
--     rate than the returned pieces, the MRP credit was used up yet part of the fee stayed reserved until exit, with
--     nothing left to buy. Now the reserve is capped at half the MRP credit still open (brand rate ≤ 50% of MRP, so no
--     replacement the shop can still order needs more).

-- Is the shop leaving? (an exit return that is not cancelled, or status exited)
create or replace function orders.shop_exiting(shop uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from orders.returns where org_id = shop and purpose = 'exit' and status <> 'cancelled')
      or coalesce((select status from identity.organisations where id = shop) = 'exited', false)
$$;

create or replace function orders.unspent_fee_credit(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select case when orders.shop_exiting(shop) then 0
    else greatest(least(
      coalesce((select sum(fee_left_paise) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
      - greatest(coalesce((select sum(s.total_brand_paise) from orders.sub_orders s join orders.b2b_orders o on o.id = s.order_id
                            where s.franchisee_id = shop and o.kind = 'replace' and s.status <> 'cancelled'), 0)
                 - coalesce((select sum(refill_left_paise) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0), 0),
      -- L3: half the MRP credit still open (same sums as orders.replace_credit)
      (coalesce((select sum(accepted_mrp) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
       - coalesce((select sum(total_mrp_paise) from orders.b2b_orders where org_id = shop and kind = 'replace' and status <> 'cancelled'), 0)) / 2),
      0) end::bigint
$$;

revoke execute on function orders.shop_exiting(uuid) from public;
grant execute on function orders.shop_exiting(uuid) to service_role;
grant execute on all functions in schema orders, settle to service_role;
