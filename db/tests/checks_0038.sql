-- Checks for migration 0038 (decision 0028): fee reserve, short fee at day 30, refill pieces returned on exit, no referral.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000e8', '919000000377');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-0000000000e8', 'franchisee', 'Shop H', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000e8', '10000000-0000-0000-0000-0000000000e8', 'franchisee_owner');
create temp table t38 as
  select (select id from catalog.skus where code = 'CLN-BXT-WHT-M') m, (select brand_rate_paise from catalog.skus where code = 'CLN-BXT-WHT-M') rm,
         x.sub_order_id, x.line_id, x.sku_id rsku, x.org_id rbrand, x.refill_price_paise rprice, x.brand_rate_paise rrate
    from orders.line_skus x join orders.sub_orders s on s.id = x.sub_order_id join orders.b2b_orders o on o.id = s.order_id
   where o.kind = 'refill' and x.refill_price_paise is not null limit 1;
grant select on t38 to authenticated;
do $$ declare t t38; begin
  select * into t from t38;
  assert t.rsku is not null, 'a refill line exists from the refill checks';
  perform ledger.post_entry('franchisee_fee_paid', 't38-fee', now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e8', 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 100000)));
  -- A refill piece (packed in a box of a refill order) and two first-stock pieces.
  insert into inventory.boxes (serial, org_id, kind, status, box_no, box_count) values ('T38BOX0001', t.rbrand, 'dispatch', 'received', 1, 1);
  insert into orders.packed_boxes (box_serial, sub_order_id, line_id, org_id, box_no, pieces, packed_by) values ('T38BOX0001', t.sub_order_id, t.line_id, t.rbrand, 1, array['T38REFIL01'], '00000000-0000-0000-0000-0000000000c1');
  insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
    ('T38REFIL01', t.rbrand, t.rsku, '10000000-0000-0000-0000-0000000000e8', 'received', now()),
    ('T38FIRST01', '10000000-0000-0000-0000-00000000000a', t.m, '10000000-0000-0000-0000-0000000000e8', 'received', now()),
    ('T38FIRST02', '10000000-0000-0000-0000-00000000000a', t.m, '10000000-0000-0000-0000-0000000000e8', 'received', now() - interval '31 days');
  insert into inventory.scan_events (piece_serial, box_serial, org_id, user_id, action, result, device_id, scanned_at)
    values ('T38REFIL01', 'T38BOX0001', t.rbrand, '00000000-0000-0000-0000-0000000000c1', 'pack', 'accepted', 't38', now());
  -- The shop paid the refill price for it.
  perform ledger.post_entry('refill_paid', 't38-refill', now(), null, 'Refill', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', t.rprice),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e8', 'account', 'stock_clearing', 'side', 'credit', 'paise', t.rrate))
    || case when t.rprice > t.rrate then jsonb_build_array(jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'credit', 'paise', t.rprice - t.rrate))
            when t.rprice < t.rrate then jsonb_build_array(jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'debit', 'paise', t.rrate - t.rprice))
            else '[]'::jsonb end);
  -- (a) The fee is reserved for the two first-stock pieces; the refill piece is not on the fee.
  assert settle.fee_reserved('10000000-0000-0000-0000-0000000000e8') = 2 * t.rm, 'reserve = brand cost of fee-funded open pieces';
  assert settle.fee_free('10000000-0000-0000-0000-0000000000e8') = 100000 - 2 * t.rm, 'free = fee − reserve';
  raise notice 'ok: the fee is reserved for the brand cost of fee-funded pieces still open (refill pieces excluded)';
end $$;

-- (a) An overdue ₹1,000 due recovers only the free fee; the rest stays a due.
do $$ declare t t38; run uuid := gen_random_uuid(); st uuid := gen_random_uuid(); begin
  select * into t from t38;
  perform ledger.post_entry('reverse_freight', 't38-owe', now(), null, 'Owed', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e8', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', null, 'account', 'qapda_freight', 'side', 'credit', 'paise', 100000)));
  insert into settle.runs (id, cutoff) values (run, now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction, due_by) values (st, run, '10000000-0000-0000-0000-0000000000e8', 'franchisee', 100000, 'due', now() - interval '1 day');
  perform set_config('qapda.st38', st::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare t t38; took bigint; begin
  select * into t from t38;
  took := settle.recover_due(current_setting('qapda.st38')::uuid);
  assert took = 100000 - 2 * t.rm, 'only the free fee was taken: ' || took;
  assert (settle.my_fee('10000000-0000-0000-0000-0000000000e8') ->> 'held_paise')::bigint = 2 * t.rm, 'the reserve stays in the fee';
  raise notice 'ok: due recovery takes only the free fee; the reserve stays for the brands';
end $$;
reset role;

-- (a) Day 30: the old first-stock piece is paid from its reserve; when the fee falls short, the rest becomes a due — never a negative fee.
select set_config('request.jwt.claim.sub', '', false);
do $$ declare t t38; pay0 bigint; begin
  select * into t from t38;
  perform settle.run_day30(now());
  assert ledger.balance('10000000-0000-0000-0000-0000000000e8', 'franchisee_fee_held') = t.rm, 'one piece paid from the fee';
  -- Take the fee down to zero (as old data could), then the second piece passes day 30.
  perform ledger.post_entry('reversal', 't38-drain', now(), null, 'Test drain', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-0000000000e8', 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', t.rm),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', t.rm)));
  update inventory.pieces set received_at = now() - interval '31 days' where serial = 'T38FIRST01';
  pay0 := ledger.balance('10000000-0000-0000-0000-0000000000e8', 'franchisee_payable');
  perform settle.run_day30(now());
  assert ledger.balance('10000000-0000-0000-0000-0000000000e8', 'franchisee_fee_held') = 0, 'fee never negative';
  assert ledger.balance('10000000-0000-0000-0000-0000000000e8', 'franchisee_payable') = pay0 - t.rm, 'the shortfall is charged to the shop';
  raise notice 'ok: day 30 pays from the fee; a shortfall becomes a due, the fee never goes below zero';
end $$;

-- (b) Exit: the refill piece returned → the shop gets back the refill price it paid; stock clearing and QAPDA's share reversed.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e8', false);
do $$ declare r jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-0000000000e8', array['T38REFIL01'], 'exit');
  perform set_config('qapda.ret38', r -> 0 ->> 'return', false);
  perform orders.send_return((r -> 0 ->> 'return')::uuid);
end $$;
select set_config('request.jwt.claim.sub', case (select rbrand from t38) when '10000000-0000-0000-0000-00000000000a' then '00000000-0000-0000-0000-0000000000a1' else '00000000-0000-0000-0000-0000000000b1' end, false);
do $$ declare t t38; r jsonb; begin
  select * into t from t38;
  r := orders.inspect_return(current_setting('qapda.ret38')::uuid, array['T38REFIL01']);
  assert (r ->> 'refill_refund_paise')::bigint = t.rprice and (r ->> 'fee_refund_paise')::bigint = 0, r::text;
  raise notice 'ok: a refill piece returned on exit refunds the refill price paid, not the fee';
end $$;
reset role;
do $$ declare t t38; begin
  select * into t from t38;
  assert ledger.balance('10000000-0000-0000-0000-0000000000e8', 'stock_clearing') = 0, 'refill money fully undone';
  assert exists (select 1 from ledger.journal_entries where idempotency_key = 'return-refill:' || current_setting('qapda.ret38')), 'reversal posted';
  raise notice 'ok: stock clearing for the refill piece is cleared';
end $$;
