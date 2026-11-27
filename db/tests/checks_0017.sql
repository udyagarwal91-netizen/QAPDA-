-- Checks for migration 0017: shop POS, GST invoice numbers, gateway payments (test stand-in), returns.
-- Builds on checks_0016: franchisee F holds received pieces 2222222222 (White S), 333333333L and 4444444446 (White M).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform pos.ring_up('10000000-0000-0000-0000-00000000000f', '2222222222'); raise exception 'FAIL: POS open while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert pos.gst_split(30000, 500) = '{"taxable": 28571, "cgst": 715, "sgst": 714}'::jsonb, 'GST inside ₹300 at 5%';
  assert pos.gst_split(99900, 1200) = '{"taxable": 89196, "cgst": 5352, "sgst": 5352}'::jsonb, 'GST inside ₹999 at 12%';
  assert pos.fy('2026-11-26 10:00+05:30') = '2627' and pos.fy('2027-03-31 23:30+05:30') = '2627' and pos.fy('2027-04-01 00:30+05:30') = '2728', 'financial year in IST';
  raise notice 'ok: POS off until switched on; GST split and financial year as in core/pos';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'pos.sales' and org_id is null;
set role authenticated;

-- What rings up: only the shop's own pieces on its shelf, at QAPDA's price (MRP).
do $$ declare r jsonb; begin
  r := pos.ring_up('10000000-0000-0000-0000-00000000000f', '22222 22222');
  assert (r ->> 'ok')::boolean and (r ->> 'price_paise')::bigint > 0 and r ->> 'hsn' is not null, 'own piece rings up at a price';
  assert r ->> 'price_paise' = (select mrp_paise::text from catalog.skus where code = 'CLN-BXT-WHT-S'), 'price is the MRP';
  r := pos.ring_up('10000000-0000-0000-0000-00000000000f', '666666666A');
  assert r ->> 'reason' = 'This piece is not in your stock', 'piece still on the way refused';
  r := pos.ring_up('10000000-0000-0000-0000-00000000000f', 'ABCDEFGHJK');
  assert r ->> 'reason' like 'This code is not a QAPDA piece%', 'unknown code refused';
  begin perform pos.create_sale('10000000-0000-0000-0000-00000000000f', array['2222222222'], 'cash'); raise exception 'FAIL: invoice without GSTIN';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only the shop''s own pieces ring up, at QAPDA''s price; no invoice without the shop''s GST number';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  assert (pos.ring_up('10000000-0000-0000-0000-0000000000f3', '2222222222') ->> 'ok')::boolean = false, 'another shop cannot sell F''s piece';
  begin perform pos.ring_up('10000000-0000-0000-0000-00000000000f', '2222222222'); raise exception 'FAIL: sold for another shop';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: another shop can neither sell F''s pieces nor sell as F';
end $$;
reset role;
insert into identity.kyc_applications (org_id, submitted_by, details, status, decided_at)
  values ('10000000-0000-0000-0000-00000000000f', '00000000-0000-0000-0000-0000000000f1',
          '{"gstin": "29AAPFU0939F1ZV", "pan": "AAPFU0939F", "address": "1 MG Road, Bengaluru"}', 'approved', now());
set role authenticated;

-- Cash: completes at once, invoice numbered, piece sold, customer remembered, no money posted.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; s pos.sales; begin
  begin perform pos.create_sale('10000000-0000-0000-0000-00000000000f', array['2222222222', '2222222222'], 'cash'); raise exception 'FAIL: same piece twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform pos.create_sale('10000000-0000-0000-0000-00000000000f', array['2222222222'], 'cash', '12345'); raise exception 'FAIL: bad mobile';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := pos.create_sale('10000000-0000-0000-0000-00000000000f', array['2222222222'], 'cash', '98765 43210');
  select * into s from pos.sales where id = (r ->> 'sale')::uuid;
  assert s.status = 'completed' and s.invoice_no = 'INV-' || pos.fy() || '-000001', 'cash sale completed with invoice 1';
  assert s.seller ->> 'gstin' = '29AAPFU0939F1ZV' and s.total_paise = s.taxable_paise + s.tax_paise, 'invoice in the shop''s name; tax adds up';
  assert (select count(*) from pos.customers where phone = '919876543210') = 1, 'customer remembered';
  assert (select status from inventory.pieces where serial = '2222222222') = 'sold', 'piece sold';
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', '2222222222') ->> 'reason') = 'This piece is already sold', 'sold piece refused';
  perform set_config('qapda.sale1', s.id::text, false);
  raise notice 'ok: a cash bill completes at once, numbered in the shop''s series; the piece is sold; the customer is remembered';
end $$;
reset role;
do $$ begin
  assert (select count(*) from ledger.journal_entries where kind like 'pos%') = 0, 'cash posts no money';
  raise notice 'ok: a cash sale posts no money';
end $$;

-- UPI: off until QAPDA sets a gateway; then the bill waits for the gateway, completes on capture and posts the money once.
set role authenticated;
do $$ begin
  begin perform pos.create_sale('10000000-0000-0000-0000-00000000000f', array['333333333L'], 'upi'); raise exception 'FAIL: UPI with no gateway';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform config.set_setting('payment_gateway', '{"mode": "mock", "fee_bps": 200}'); raise exception 'FAIL: shop set the gateway';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: UPI and card wait for QAPDA to set the gateway; only QAPDA sets it';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select config.set_setting('payment_gateway', '{"mode": "mock", "fee_bps": 200}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; s pos.sales; pay uuid; begin
  r := pos.create_sale('10000000-0000-0000-0000-00000000000f', array['333333333L'], 'upi');
  assert r ->> 'status' = 'awaiting_payment' and (r -> 'payment' ->> 'test_mode')::boolean, 'UPI bill waits for the (test) gateway';
  pay := (r -> 'payment' ->> 'id')::uuid;
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', '333333333L') ->> 'reason') = 'This piece is in a bill waiting for payment', 'piece held by the waiting bill';
  assert (select status from inventory.pieces where serial = '333333333L') = 'received', 'not sold until paid';
  perform payments.test_decide(pay, true);
  select * into s from pos.sales where id = (r ->> 'sale')::uuid;
  assert s.status = 'completed' and s.invoice_no = 'INV-' || pos.fy() || '-000002', 'paid bill completed with invoice 2';
  assert (select status from payments.payments where id = pay) = 'captured', 'payment captured';
  perform set_config('qapda.pay2', pay::text, false);
  perform set_config('qapda.total2', s.total_paise::text, false);
  raise notice 'ok: a UPI bill completes only when the gateway confirms the money';
end $$;
reset role;
do $$ declare pay uuid := current_setting('qapda.pay2')::uuid; tot bigint := current_setting('qapda.total2')::bigint; fee bigint; begin
  perform payments.capture(pay, 'pay_again');   -- the gateway repeats its confirmation
  fee := (tot * 200 + 5000) / 10000;
  assert (select fee_paise from payments.payments where id = pay) = fee, 'gateway fee 2%';
  assert (select count(*) from ledger.journal_entries where kind = 'pos_digital_payment') = 1, 'posted once';
  assert (select sum(paise) from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.kind = 'pos_digital_payment' and a.kind = 'franchisee_payable' and a.org_id = '10000000-0000-0000-0000-00000000000f' and l.side = 'credit') = tot,
    'shop credited the full bill (QAPDA pays the gateway fee, decision 0027)';
  assert (select sum(paise) from ledger.journal_lines l join ledger.journal_entries e on e.id = l.entry_id
          where e.kind = 'pos_digital_payment' and l.side = 'debit' and l.account_id = (select id from ledger.accounts where org_id is null and kind = 'escrow_cash')) = tot - fee,
    'QAPDA holds the money';
  raise notice 'ok: UPI money posts once: QAPDA holds it, the shop is owed the full bill, QAPDA pays the gateway fee';
end $$;

-- Card payment fails: the bill is cancelled and the piece can be sold again.
set role authenticated;
do $$ declare r jsonb; begin
  r := pos.create_sale('10000000-0000-0000-0000-00000000000f', array['4444444446'], 'card');
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, false);
  begin perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true); raise exception 'FAIL: failed payment captured';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform pos.cancel_sale((r ->> 'sale')::uuid);
  assert (select status from pos.sales where id = (r ->> 'sale')::uuid) = 'cancelled' and (select invoice_no from pos.sales where id = (r ->> 'sale')::uuid) is null, 'cancelled, no invoice number used';
  assert (pos.ring_up('10000000-0000-0000-0000-00000000000f', '4444444446') ->> 'ok')::boolean, 'piece free again';
  raise notice 'ok: a failed payment leaves the piece free and uses no invoice number';
end $$;

-- Return: piece back to stock, credit note numbered, once only.
do $$ declare r jsonb; sale uuid := current_setting('qapda.sale1')::uuid; begin
  begin perform pos.return_pieces(sale, array['4444444446']); raise exception 'FAIL: returned a piece not on the bill';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := pos.return_pieces(sale, array['2222222222'], 'wrong size');
  assert r ->> 'credit_note_no' = 'CN-' || pos.fy() || '-000001', 'credit note 1';
  assert (select status from inventory.pieces where serial = '2222222222') = 'received', 'piece back on the shelf';
  begin perform pos.return_pieces(sale, array['2222222222']); raise exception 'FAIL: returned twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: a returned piece goes back to stock with a numbered credit note, once';
end $$;

-- Walls: others see nothing; apps cannot write sales, payments or the ledger directly; test payments end with the live gateway.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  assert (select count(*) from pos.sales) = 0 and (select count(*) from payments.payments) = 0 and (select count(*) from pos.customers) = 0, 'other shop sees nothing';
  raise notice 'ok: another shop sees none of F''s bills, payments or customers';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  assert (select count(*) from pos.sales) = 0, 'brand sees no shop bills';
  begin insert into pos.sales (org_id, method, status, total_paise, taxable_paise, tax_paise, seller, created_by)
    values ('10000000-0000-0000-0000-00000000000f', 'cash', 'completed', 1, 1, 0, '{}', gen_random_uuid()); raise exception 'FAIL: app wrote a sale';
  exception when insufficient_privilege then null; end;
  begin perform ledger.post_entry('x', 'x', now(), null, null, '[]'); raise exception 'FAIL: app posted to the ledger';
  exception when insufficient_privilege then null; end;
  begin perform payments.capture(current_setting('qapda.pay2')::uuid, 'x'); raise exception 'FAIL: app captured a payment';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: brands see no shop bills; apps cannot write bills, capture payments or post to the ledger';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select config.set_setting('payment_gateway', '{"mode": "razorpay", "fee_bps": 200}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; begin
  r := pos.create_sale('10000000-0000-0000-0000-00000000000f', array['4444444446'], 'upi');
  begin perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true); raise exception 'FAIL: test payment with the live gateway';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform pos.cancel_sale((r ->> 'sale')::uuid);
  raise notice 'ok: test payments are refused once the live gateway is on';
end $$;
reset role;
