-- Checks for migration 0051 (money review of 0049, findings L1 and L3).
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000005b', '919000000397');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000005b', 'franchisee', 'Shop L51', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000005b', '10000000-0000-0000-0000-00000000005b', 'franchisee_owner');
do $$ declare m uuid := (select id from catalog.skus where code = 'CLN-BXT-WHT-M'); begin
  perform ledger.post_entry('franchisee_fee_paid', 't51-fee', now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 30000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000005b', 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 30000)));
  insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
    ('T51SLOW001', '10000000-0000-0000-0000-00000000000a', m, '10000000-0000-0000-0000-00000000005b', 'received', now()),
    ('T51KEEP001', '10000000-0000-0000-0000-00000000000a', m, '10000000-0000-0000-0000-00000000005b', 'received', now());
end $$;
-- K1 setup: fee ₹300, two ₹120 pieces, one accepted for Replace.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000005b', false);
do $$ declare r jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-00000000005b', array['T51SLOW001'], 'replace');
  perform set_config('qapda.ret51', r -> 0 ->> 'return', false);
  perform orders.send_return((r -> 0 ->> 'return')::uuid);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select orders.inspect_return(current_setting('qapda.ret51')::uuid, array['T51SLOW001']) is not null as inspected;
-- L1: the shop packs a Refund (exit) box and cancels it. It is not leaving: the credit stays reserved.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000005b', false);
do $$ declare r jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-00000000005b', array['T51KEEP001'], 'exit');
  perform orders.cancel_return((r -> 0 ->> 'return')::uuid);
end $$;
reset role;
do $$ begin
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000005b') = 12000, 'cancelled exit box does not release the credit';
  assert settle.fee_reserved('10000000-0000-0000-0000-00000000005b') = 24000 and settle.fee_free('10000000-0000-0000-0000-00000000005b') = 6000,
    'K1: only ₹60 free for a due recovery';
  raise notice 'ok: a cancelled exit box keeps the Replace credit reserved (L1)';
end $$;
-- The shop starts an exit for real: the credit is released (decision 0035).
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000005b', false);
do $$ declare r jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-00000000005b', array['T51KEEP001'], 'exit');
  perform orders.send_return((r -> 0 ->> 'return')::uuid);   -- released once the box is sent (0054 M1)
end $$;
reset role;
do $$ begin
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000005b') = 0, 'released once the exit starts (decision 0035)';
  raise notice 'ok: once an exit starts, unspent credit is released';
end $$;
-- L3: MRP credit used up by a replacement with a lower brand rate: nothing stays reserved.
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000005c', 'franchisee', 'Shop L51b', 'approved');
insert into orders.returns (org_id, brand_id, purpose, box_serial, pieces, mrp_paise, status, accepted, missing, accepted_mrp, refund_paise, created_by, inspected_at, fee_left_paise)
  values ('10000000-0000-0000-0000-00000000005c', '10000000-0000-0000-0000-00000000000a', 'replace', 'T51RETBX2', array['T51X1','T51X2','T51X3'], 60000, 'inspected',
          array['T51X1','T51X2','T51X3'], '{}', 60000, 0, '00000000-0000-0000-0000-00000000005b', now(), 30000);
do $$ begin
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000005c') = 30000, 'unspent before ordering (₹300 brand cost, ₹600 MRP credit)';
  insert into orders.b2b_orders (id, org_id, kind, status, total_mrp_paise, limit_paise, placed_by)
    values ('51000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000005c', 'replace', 'placed', 30000, 0, '00000000-0000-0000-0000-00000000005b');
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces)
    values ('51000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000005c', 'placed', 30000, 12000, 1);
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000005c') = 15000, 'half the ₹300 MRP credit left caps the reserve at ₹150';
  insert into orders.b2b_orders (id, org_id, kind, status, total_mrp_paise, limit_paise, placed_by)
    values ('51000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-00000000005c', 'replace', 'placed', 30000, 0, '00000000-0000-0000-0000-00000000005b');
  insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces)
    values ('51000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000005c', 'placed', 30000, 12000, 1);
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000005c') = 0, 'MRP credit used up: nothing left reserved (was ₹60 until exit)';
  raise notice 'ok: the credit reserve ends when the MRP credit is used up (L3)';
end $$;
