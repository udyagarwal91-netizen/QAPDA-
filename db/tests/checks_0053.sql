-- Checks for migration 0053 (L4): one brand cancelling its part of a Replace order gives that part's credit back.
reset role;
do $$ declare shop uuid := '10000000-0000-0000-0000-00000000004a'; o uuid := '53000000-0000-0000-0000-000000000001'; before bigint; begin
  before := (select coalesce(sum(accepted_mrp), 0) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected') - orders.replace_mrp_used(shop);
  insert into orders.b2b_orders (id, org_id, kind, status, total_mrp_paise, limit_paise, placed_by) values (o, shop, 'replace', 'placed', 60000, 0, '00000000-0000-0000-0000-00000000004a');
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces) values
    (o, '10000000-0000-0000-0000-00000000000a', shop, 'placed', 30000, 12000, 1),
    (o, '10000000-0000-0000-0000-00000000000b', shop, 'placed', 30000, 12000, 1);
  assert orders.replace_mrp_used(shop) = (select coalesce(sum(s.total_mrp_paise), 0) from orders.sub_orders s join orders.b2b_orders b on b.id = s.order_id where s.franchisee_id = shop and b.kind = 'replace' and s.status <> 'cancelled' and b.status <> 'cancelled'), 'used = brand parts';
  update orders.sub_orders set status = 'cancelled' where order_id = o and org_id = '10000000-0000-0000-0000-00000000000b';
  assert orders.replace_mrp_used(shop) = before * 0 + (select coalesce(sum(s.total_mrp_paise), 0) from orders.sub_orders s join orders.b2b_orders b on b.id = s.order_id where s.franchisee_id = shop and b.kind = 'replace' and s.status <> 'cancelled' and b.status <> 'cancelled'), 'cancelled part not counted';
  assert (select coalesce(sum(accepted_mrp), 0) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected') - orders.replace_mrp_used(shop) = before - 30000, 'only the ₹300 still ordered uses credit';
  update orders.b2b_orders set status = 'cancelled' where id = o; update orders.sub_orders set status = 'cancelled' where order_id = o;
  raise notice 'ok: one brand cancelling its part of a Replace order gives that part of the credit back (L4)';
end $$;
