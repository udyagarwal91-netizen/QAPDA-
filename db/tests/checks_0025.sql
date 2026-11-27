-- Checks for migration 0025: Try and Buy at the door, customer returns with reverse pickup, refunds, online GST invoice,
-- settlement on what was kept. Builds on checks_0023 (shop F online; customer c9; B2CTEST003 White M still on F's shelf).
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at)
  select s, '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = c), '10000000-0000-0000-0000-00000000000f', 'received', now()
    from (values ('B2CTEST005', 'CLN-BXT-WHT-M'), ('B2CTEST006', 'CLN-BXT-WHT-S')) v(s, c);
create temp table if not exists ck as select (select id from catalog.skus where code = 'CLN-BXT-WHT-M') m, (select id from catalog.skus where code = 'CLN-BXT-WHT-S') s;
grant select on ck to authenticated;
update catalog.products set try_and_buy = true, returnable = true where base_code = 'CLN-BXT';
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare r jsonb; begin
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', (select m from ck), 'qty', 2), jsonb_build_object('sku_id', (select s from ck), 'qty', 1)),
       '12 MG Road, Bengaluru', 12.975, 77.598, 'upi');
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  perform set_config('qapda.o2', r ->> 'order', false);
end $$;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare o uuid := current_setting('qapda.o2')::uuid; s_line uuid; r jsonb; code text; begin
  perform b2c.accept(o);
  perform b2c.pick(o, array['B2CTEST003', 'B2CTEST005', 'B2CTEST006']);
  perform b2c.handover(o, 'own');
  s_line := (select id from b2c.order_lines where order_id = o and piece_serial = 'B2CTEST006');
  code := (select x.otp from b2c.orders x where x.id = o);
  begin perform b2c.deliver(o, code, array[gen_random_uuid()]); raise exception 'FAIL: returned a line not on the order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := b2c.deliver(o, code, array[s_line]);
  assert (r ->> 'refund_paise')::bigint = 30000 and r ->> 'invoice_no' like 'INV-%', 'S handed back at the door, refunded; invoice issued';
  assert (select status from inventory.pieces where serial = 'B2CTEST006') = 'received', 'door return back on the shelf';
  assert (select count(*) from b2c.order_lines where order_id = o and taxable_paise is not null) = 2, 'invoice lines for the 2 kept';
  raise notice 'ok: Try and Buy: a piece handed back at the door is refunded at once and restocked; the GST invoice covers what was kept';
end $$;

-- Standard return within 12 hours: non-returnable refused; QAPDA approves; the shop's boy collects; the shop scans it back.
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
reset role;
update catalog.products set returnable = false where base_code = 'CLN-BXT';
set role authenticated;
do $$ declare o uuid := current_setting('qapda.o2')::uuid; m uuid := (select id from b2c.order_lines where order_id = current_setting('qapda.o2')::uuid and piece_serial = 'B2CTEST005'); begin
  begin perform b2c.request_return(o, array[m], 'Too small'); raise exception 'FAIL: non-returnable returned';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: non-returnable items cannot be returned';
end $$;
reset role;
update catalog.products set returnable = true where base_code = 'CLN-BXT';
set role authenticated;
do $$ declare o uuid := current_setting('qapda.o2')::uuid; m uuid := (select id from b2c.order_lines where order_id = current_setting('qapda.o2')::uuid and piece_serial = 'B2CTEST005'); begin
  begin perform b2c.request_return(o, array[m], ''); raise exception 'FAIL: return without reason';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform set_config('qapda.ret', b2c.request_return(o, array[m], 'Too small')::text, false);
  raise notice 'ok: the customer asks to return within 12 hours, with a reason';
end $$;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert b2c.settle_due(now() + interval '13 hours') = 0, 'not settled while a return is open';
  perform b2c.decide_return(current_setting('qapda.ret')::uuid, true, null);
  raise notice 'ok: settlement waits while a return is open; QAPDA approves';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; begin
  begin perform b2c.return_pickup(current_setting('qapda.ret')::uuid, null, array['B2CTEST003']); raise exception 'FAIL: wrong piece collected';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform b2c.return_pickup(current_setting('qapda.ret')::uuid, null, array['B2CTEST005']);
  r := b2c.return_received(current_setting('qapda.ret')::uuid, array['B2CTEST005']);
  assert (r ->> 'refund_paise')::bigint = 30000 and r ->> 'credit_note_no' like 'CN-%' and (r ->> 'pickup_cost_paise')::bigint = 0, 'refund, credit note, no pickup cost for own boy';
  assert (select status from inventory.pieces where serial = 'B2CTEST005') = 'received', 'back on the shelf';
  raise notice 'ok: the shop''s boy collects the exact piece; the shop scans it back; the customer is refunded with a credit note';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert b2c.settle_due(now() + interval '13 hours') = 1, 'settled once the return is done';
  raise notice 'ok: the order settles after the return';
end $$;
reset role;
do $$ declare o uuid := current_setting('qapda.o2')::uuid; begin
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.idempotency_key = 'b2c-sale:' || o and a.kind = 'franchisee_payable' and l.side = 'credit') = 30000 - 4500 - 1840, 'shop gets the kept piece less 15% and the gateway fee';
  assert ledger.balance(null, 'collections_pending') = 0, 'nothing left held';
  raise notice 'ok: the shop is credited only for what the customer kept; all customer money accounted for';
end $$;
