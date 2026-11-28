-- Checks for migration 0049 (K1, decision 0035): fee stays reserved for Replace credit not yet spent; released on exit.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000004a', '919000000396');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000004a', 'franchisee', 'Shop L49', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000004a', '10000000-0000-0000-0000-00000000004a', 'franchisee_owner');
create temp table t49 as select (select id from catalog.skus where code = 'CLN-BXT-WHT-M') m, (select brand_rate_paise from catalog.skus where code = 'CLN-BXT-WHT-M') rm;
grant select on t49 to authenticated;
do $$ declare t t49; begin
  select * into t from t49;
  perform ledger.post_entry('franchisee_fee_paid', 't49-fee', now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000004a', 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 100000)));
  insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
    ('T49SLOW001', '10000000-0000-0000-0000-00000000000a', t.m, '10000000-0000-0000-0000-00000000004a', 'received', now()),
    ('T49KEEP001', '10000000-0000-0000-0000-00000000000a', t.m, '10000000-0000-0000-0000-00000000004a', 'received', now());
  assert settle.fee_reserved('10000000-0000-0000-0000-00000000004a') = 2 * t.rm, 'two first-stock pieces reserved';
end $$;
-- The slow piece goes back for Replace and the brand accepts it.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000004a', false);
do $$ declare r jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-00000000004a', array['T49SLOW001'], 'replace');
  perform set_config('qapda.ret49', r -> 0 ->> 'return', false);
  perform orders.send_return((r -> 0 ->> 'return')::uuid);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select orders.inspect_return(current_setting('qapda.ret49')::uuid, array['T49SLOW001']);
reset role;
do $$ declare t t49; begin
  select * into t from t49;
  assert (select fee_left_paise from orders.returns where id = current_setting('qapda.ret49')::uuid) = t.rm, 'fee-funded part recorded';
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000004a') = t.rm, 'unspent credit';
  assert settle.fee_reserved('10000000-0000-0000-0000-00000000004a') = 2 * t.rm, 'the returned piece''s brand cost stays reserved until the replacement is ordered';
  raise notice 'ok: fee stays reserved for Replace credit not yet spent (K1)';
  -- Once the replacement is ordered, the reserve moves to the ordered goods (no double count).
  insert into orders.b2b_orders (id, org_id, kind, status, total_mrp_paise, limit_paise, placed_by)
    values ('49000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000004a', 'replace', 'placed', 30000, 0, '00000000-0000-0000-0000-00000000004a');
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces)
    values ('49000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000004a', 'placed', 30000, t.rm, 1);
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000004a') = 0, 'credit used by the order';
  assert settle.fee_reserved('10000000-0000-0000-0000-00000000004a') = 2 * t.rm, 'reserve unchanged: now held for the ordered replacement';
  raise notice 'ok: the replacement order takes over the reserve, counted once';
  -- Undo the order: credit unspent again; then an exit releases it (decision 0034 §3).
  update orders.sub_orders set status = 'cancelled' where order_id = '49000000-0000-0000-0000-000000000001';
  update orders.b2b_orders set status = 'cancelled' where id = '49000000-0000-0000-0000-000000000001';   -- as orders.cancel_sub_order does for its last sub-order (0051 L3)
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000004a') = t.rm, 'cancelled order gives the credit back';
  insert into orders.returns (org_id, brand_id, purpose, box_serial, pieces, mrp_paise, status, created_by)
    values ('10000000-0000-0000-0000-00000000004a', '10000000-0000-0000-0000-00000000000a', 'exit', 'T49EXITBX1', array['T49KEEP001'], 30000, 'sent', '00000000-0000-0000-0000-00000000004a');   -- sent (0054 M1)
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000004a') = 0, 'released when the shop starts an exit';
  raise notice 'ok: unspent Replace credit is released when the shop exits';
end $$;
