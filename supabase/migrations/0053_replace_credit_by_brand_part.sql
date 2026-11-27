-- 0053 Replace credit counts each brand's part of a Replace order (money review "Review of 0049", finding L4). Additive.
-- MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8). Posts no entry. Decision 0037.
--
-- L4 (pre-existing since 0021): Replace credit was reduced by the whole Replace order (b2b_orders.total_mrp_paise) unless
--     the whole order was cancelled. When one brand cancels its part of a multi-brand Replace order, the parent order
--     stays open, so the shop never got that part of its credit back. Example: ₹600 Replace order, ₹300 from each of two
--     brands; one brand cancels; the shop's credit stayed ₹0 instead of ₹300. Now credit is reduced only by the brand
--     parts (sub-orders) that are not cancelled. 0051's cap on the reserved fee uses the same sum.

-- MRP of Replace goods ordered and not cancelled (brand parts).
create or replace function orders.replace_mrp_used(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(s.total_mrp_paise), 0)::bigint from orders.sub_orders s join orders.b2b_orders o on o.id = s.order_id
   where s.franchisee_id = shop and o.kind = 'replace' and o.status <> 'cancelled' and s.status <> 'cancelled'
$$;

create or replace function orders.replace_credit(shop uuid) returns bigint
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or identity.can_act(shop, array['franchisee_owner'])) then raise exception 'Not allowed'; end if;
  return coalesce((select sum(accepted_mrp) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
       - orders.replace_mrp_used(shop);
end $$;

create or replace function orders.unspent_fee_credit(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select case when orders.shop_exiting(shop) then 0
    else greatest(least(
      coalesce((select sum(fee_left_paise) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
      - greatest(coalesce((select sum(s.total_brand_paise) from orders.sub_orders s join orders.b2b_orders o on o.id = s.order_id
                            where s.franchisee_id = shop and o.kind = 'replace' and s.status <> 'cancelled'), 0)
                 - coalesce((select sum(refill_left_paise) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0), 0),
      -- L3: half the MRP credit still open (same sums as orders.replace_credit, 0053)
      (coalesce((select sum(accepted_mrp) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
       - orders.replace_mrp_used(shop)) / 2),
      0) end::bigint
$$;

revoke execute on function orders.replace_mrp_used(uuid) from public;
grant execute on function orders.replace_mrp_used(uuid) to service_role;
