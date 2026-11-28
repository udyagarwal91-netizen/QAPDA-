-- Checks for migration 0021: returns to the brand — Replace (credit, no money) and Refund on exit (half MRP from the fee).
-- Builds on checks_0020. Pieces for F are added here: four White M received today, one received today, one 31 days ago.
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at)
  select s, '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), '10000000-0000-0000-0000-00000000000f', 'received', at
    from (values ('RPL0000001', now()), ('RPL0000002', now()), ('RPL0000003', now()), ('RPL0000004', now()), ('RETURNTST1', now()), ('OLDPIECE01', now() - interval '31 days')) v(s, at);
create or replace function pg_temp.box1() returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('unit_id', (select id from catalog.selling_units where code = 'CLN-BXT-SP'), 'boxes', 1, 'contents', jsonb_build_array(
    jsonb_build_object('sku_id', (select id from catalog.skus where code = 'CLN-BXT-WHT-S'), 'qty', 1),
    jsonb_build_object('sku_id', (select id from catalog.skus where code = 'CLN-BXT-WHT-M'), 'qty', 2),
    jsonb_build_object('sku_id', (select id from catalog.skus where code = 'CLN-BXT-WHT-L'), 'qty', 1))))
$$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform orders.check_return_piece('10000000-0000-0000-0000-00000000000f', 'RPL0000001'); raise exception 'FAIL: returns while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: returns are off until switched on';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'orders.returns' and org_id is null;
set role authenticated;

do $$ declare r jsonb; begin
  r := orders.check_return_piece('10000000-0000-0000-0000-00000000000f', 'rpl00 00001');
  assert (r ->> 'ok')::boolean and r ->> 'brand' = 'Brand A', 'piece can go back to Brand A';
  assert orders.check_return_piece('10000000-0000-0000-0000-00000000000f', 'OLDPIECE01') ->> 'reason' = 'Past the 30-day return window', 'past 30 days refused';
  assert orders.check_return_piece('10000000-0000-0000-0000-00000000000f', '2222222222') ->> 'reason' like 'This piece is sold%', 'sold piece refused';
  assert orders.check_return_piece('10000000-0000-0000-0000-00000000000f', '666666666A') ->> 'reason' = 'This piece is not in your stock', 'not his piece refused';
  begin perform orders.pack_returns('10000000-0000-0000-0000-00000000000f', array['RPL0000001', 'OLDPIECE01'], 'replace'); raise exception 'FAIL: packed an old piece';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only the shop''s own pieces in stock and within 30 days can go back';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e9', false);
do $$ begin
  begin perform orders.pack_returns('10000000-0000-0000-0000-00000000000f', array['RPL0000001'], 'replace'); raise exception 'FAIL: cashier sent goods back';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only the owner sends goods back';
end $$;

-- Pack: a replace box and an exit box; pieces leave the sellable stock.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; e jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-00000000000f', array['RPL0000001', 'RPL0000002', 'RPL0000003', 'RPL0000004'], 'replace');
  assert jsonb_array_length(r) = 1 and (r -> 0 ->> 'pieces')::int = 4 and (r -> 0 ->> 'mrp_paise')::bigint = 120000, 'one box of 4, ₹1,200';
  assert inventory.serial_valid(r -> 0 ->> 'box'), 'return box serial is a valid QAPDA serial';
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', 'RPL0000001') ->> 'ok')::boolean = false, 'packed piece cannot be sold';
  e := orders.pack_returns('10000000-0000-0000-0000-00000000000f', array['AUDITTEST1', 'RETURNTST1'], 'exit');
  perform set_config('qapda.ret_r', r -> 0 ->> 'return', false); perform set_config('qapda.ret_e', e -> 0 ->> 'return', false);
  raise notice 'ok: pieces packed into return boxes (one per brand); they can no longer be sold';
end $$;

-- Send: reverse freight is the shop's.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select config.set_setting('reverse_freight_per_box', '{"paise": 5000}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  perform orders.send_return(current_setting('qapda.ret_r')::uuid);
  perform orders.send_return(current_setting('qapda.ret_e')::uuid);
  begin perform orders.cancel_return(current_setting('qapda.ret_r')::uuid); raise exception 'FAIL: cancelled a sent return';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: boxes sent; a sent return cannot be cancelled';
end $$;
reset role;
do $$ begin
  assert (select count(*) from ledger.journal_entries where kind = 'reverse_freight') = 2, 'freight posted per box';
  assert (select sum(paise) from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.kind = 'reverse_freight' and a.kind = 'franchisee_payable' and l.side = 'debit') = 10000, 'shop pays ₹50 per box';
  raise notice 'ok: reverse freight (₹50 a box, set by QAPDA) is debited to the shop';
end $$;

-- The brand inspects: replace box complete → credit; exit box with a piece missing → refund half of what arrived, missing raised.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  begin perform orders.inspect_return(current_setting('qapda.ret_r')::uuid, array['RPL0000001']); raise exception 'FAIL: other brand inspected';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only the brand the box is addressed to can inspect it';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare m int := (select stock from catalog.skus where code = 'CLN-BXT-WHT-M'); r jsonb; begin
  r := orders.inspect_return(current_setting('qapda.ret_r')::uuid, array['RPL0000001', 'RPL0000002', 'RPL0000003', 'RPL0000004']);
  assert jsonb_array_length(r -> 'found') = 4 and (r ->> 'refund_paise')::bigint = 0, 'replace: all found, no money';
  assert (select stock from catalog.skus where code = 'CLN-BXT-WHT-M') = m + 4, 'back in the brand''s stock';
  r := orders.inspect_return(current_setting('qapda.ret_e')::uuid, array['AUDITTEST1']);
  assert r -> 'missing' = '["RETURNTST1"]'::jsonb and (r ->> 'refund_paise')::bigint = 15000, 'exit: refund half of ₹300; one missing';
  raise notice 'ok: the brand restocks what arrived; exit refund is half the MRP of what arrived; missing is raised';
end $$;
reset role;
do $$ begin
  assert (select status from inventory.pieces where serial = 'RPL0000001') = 'printed' and (select holder_org_id from inventory.pieces where serial = 'RPL0000001') is null, 'piece back with the brand';
  assert (select status from inventory.pieces where serial = 'RETURNTST1') = 'returned', 'missing piece still in limbo';
  assert (select count(*) from orders.discrepancies where kind = 'return_missing' and pieces = array['RETURNTST1']) = 1, 'missing raised';
  assert (select sum(paise) from ledger.journal_lines l join ledger.journal_entries e on e.id = l.entry_id where e.kind = 'fee_refund' and l.side = 'debit') = 15000, 'refund from the fee held';
  raise notice 'ok: refund posted from the fee held to the shop''s balance; the missing piece waits for QAPDA''s decision';
end $$;

-- Replace order: up to the credit, no money.
-- Since 0057 (Param, decision 0038) a shop whose Refund box is on its way cannot place Replace orders. Shop F sent one
-- above, so: check the refusal, then treat that exit box as not sent for the rest of this test only, and put it back.
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform orders.place_replace('10000000-0000-0000-0000-00000000000f', pg_temp.box1()); raise exception 'FAIL: replace while leaving';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%Refund box is on its way%', sqlerrm; end;
  raise notice 'ok: a shop whose Refund box is on its way cannot place Replace orders (decision 0038)';
end $$;
reset role;
update orders.returns set status = 'cancelled' where id = current_setting('qapda.ret_e')::uuid;   -- test only, restored below
set role authenticated;
do $$ declare o uuid; n int := (select count(*) from ledger.journal_entries); begin
  assert orders.replace_credit('10000000-0000-0000-0000-00000000000f') = 120000, 'credit ₹1,200';
  o := orders.place_replace('10000000-0000-0000-0000-00000000000f', pg_temp.box1());
  assert (select kind || ':' || status from orders.b2b_orders where id = o) = 'replace:placed', 'replace order to the brand';
  assert orders.replace_credit('10000000-0000-0000-0000-00000000000f') = 0, 'credit used';
  begin perform orders.place_replace('10000000-0000-0000-0000-00000000000f', pg_temp.box1()); raise exception 'FAIL: replace without credit';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: replace credit buys fast sellers of equal value; no credit, no replace';
end $$;
reset role;
update orders.returns set status = 'inspected' where id = current_setting('qapda.ret_e')::uuid;   -- restored
do $$ begin
  assert (select count(*) from ledger.journal_entries where kind in ('refill_paid') and order_id in (select id from orders.b2b_orders where kind = 'replace')) = 0, 'replace posts no money';
  raise notice 'ok: a replace order moves no money';
end $$;
