-- 0047 Fix from the review of 0045 (docs/reviews/money-review-pr2.md, "Review of 0045", finding H1). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). Posts no entry; changes only how much of the
-- fee is reserved.
--
-- H1: the fee reserve counted replacement goods (held, on the way or ordered) at their full brand cost, although the
--     day-30 close pays them first from left-over refill money (0038/0045) and only the rest from the fee. The fee was
--     therefore over-reserved by up to the left-over refill money: an exit refund could be cut (the cut part then stays
--     in the fee after day 30 and nothing refunds it), and a due recovery could take less than the free fee.
--     Now the replacement part of the reserve is its brand cost less the left-over refill money (never below zero) —
--     exactly what day 30 will take from the fee for it. Everything else is as 0045.

-- Fee-funded goods not yet received, by order kind (same two parts as 0045's orders.fee_goods_not_received).
create or replace function orders.fee_goods_not_received_by_kind(shop uuid) returns table (kind text, paise bigint)
language sql stable security definer set search_path = '' as $$
  select o.kind, s.total_brand_paise::bigint
    from orders.sub_orders s join orders.b2b_orders o on o.id = s.order_id
   where s.franchisee_id = shop and o.kind <> 'refill' and s.status in ('awaiting_payment', 'placed', 'packing')
  union all
  select c ->> 'kind', (c ->> 'brand_rate_paise')::bigint
    from inventory.unreceived_in_boxes(array(
           select pb.box_serial::text from orders.packed_boxes pb join orders.sub_orders s on s.id = pb.sub_order_id
             join orders.b2b_orders o on o.id = s.order_id
            where s.franchisee_id = shop and o.kind <> 'refill' and s.status = 'dispatched' and pb.unpacked_at is null)) u
    cross join lateral (select orders.piece_cost(u.box, u.sku_id) c) x
$$;

create or replace function settle.fee_reserved(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  with g as (
    select c ->> 'kind' kind, (c ->> 'brand_rate_paise')::bigint paise
      from inventory.open_pieces(shop) p cross join lateral (select orders.piece_cost(p.origin_box, p.sku_id) c) x
     where c ->> 'kind' <> 'refill'
    union all
    select kind, paise from orders.fee_goods_not_received_by_kind(shop))
  select (coalesce(sum(paise) filter (where kind <> 'replace'), 0)
        + greatest(coalesce(sum(paise) filter (where kind = 'replace'), 0) - settle.refill_money_free(shop), 0))::bigint
    from g
$$;

revoke execute on function orders.fee_goods_not_received_by_kind(uuid) from public;
grant execute on function orders.fee_goods_not_received_by_kind(uuid) to service_role;
