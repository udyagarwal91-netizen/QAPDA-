-- Checks for migration 0020: refill orders (any product, within the free limit, paid through the gateway or balance).
-- Builds on checks_0014–0019: F (limit ₹20,000) has placed its first order; CLN-BXT SP box = White S1 M2 L1, MRP ₹300,
-- brand rate ₹120 each. Gateway was left in live mode by checks_0017; QAPDA switches it back to the test gateway here.
create temp table if not exists rf as select
  (select id from catalog.selling_units where code = 'CLN-BXT-SP') sp,
  (select id from catalog.skus where code = 'CLN-BXT-WHT-S') ws, (select id from catalog.skus where code = 'CLN-BXT-WHT-M') wm,
  (select id from catalog.skus where code = 'CLN-BXT-WHT-L') wl;
grant select on rf to authenticated;
create or replace function pg_temp.box(n int) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('unit_id', sp, 'boxes', n, 'contents', jsonb_build_array(
    jsonb_build_object('sku_id', ws, 'qty', 1), jsonb_build_object('sku_id', wm, 'qty', 2), jsonb_build_object('sku_id', wl, 'qty', 1)))) from rf
$$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
select config.set_setting('payment_gateway', '{"mode": "mock", "fee_bps": 200}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(1), 'upi'); raise exception 'FAIL: refill while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: refill is off until switched on';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'orders.refill' and org_id is null;
set role authenticated;

-- Room and prices.
do $$ declare r jsonb := orders.refill_room('10000000-0000-0000-0000-00000000000f'); pr jsonb; bps int; begin
  assert (r ->> 'limit_paise')::bigint = 2000000 and (r ->> 'first_done')::boolean, 'limit and first order';
  assert (r ->> 'free_paise')::bigint = (r ->> 'limit_paise')::bigint - (r ->> 'stock_paise')::bigint - (r ->> 'on_the_way_paise')::bigint, 'free = limit − stock − on the way';
  pr := orders.refill_prices('10000000-0000-0000-0000-00000000000f', array[(select wm from rf)]);
  bps := (pr -> (select wm::text from rf) ->> 'margin_bps')::int;
  assert (pr -> (select wm::text from rf) ->> 'refill_price_paise')::bigint = 30000 - (30000 * bps + 5000) / 10000, 'refill price = MRP − margin';
  perform set_config('qapda.free', r ->> 'free_paise', false);
  raise notice 'ok: the shop sees its free limit and its refill price per piece';
end $$;

-- Too big, then a good UPI refill that waits for payment.
do $$ declare r jsonb; o uuid; free bigint := current_setting('qapda.free')::bigint; begin
  begin perform orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box((free / 120000 + 1)::int), 'upi'); raise exception 'FAIL: over the free limit';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%free in your limit%', sqlerrm; end;
  r := orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(2), 'upi');
  o := (r ->> 'order')::uuid;
  assert r ->> 'status' = 'awaiting_payment' and (r ->> 'total_mrp_paise')::bigint = 240000, 'waits for payment; ₹2,400 at MRP';
  assert (r ->> 'pay_paise')::bigint = (select sum(qty * refill_price_paise) from orders.line_skus x join orders.sub_orders s on s.id = x.sub_order_id where s.order_id = o), 'pay = refill prices';
  assert (select status from orders.sub_orders where order_id = o) = 'awaiting_payment', 'brand cannot pack yet';
  begin perform orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(1), 'card'); raise exception 'FAIL: two unpaid refills';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (orders.refill_room('10000000-0000-0000-0000-00000000000f') ->> 'on_the_way_paise')::bigint >= 240000, 'counts as on the way';
  perform set_config('qapda.r1', o::text, false); perform set_config('qapda.p1', r -> 'payment' ->> 'id', false);
  raise notice 'ok: a refill over the free limit is refused; a good one waits for payment and holds the goods';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  begin perform orders.start_packing((select id from orders.sub_orders where order_id = current_setting('qapda.r1')::uuid)); raise exception 'FAIL: packed unpaid';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: the brand cannot pack an unpaid refill';
end $$;

-- Paid through the (test) gateway: released to the brand; refill_paid posted once.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
select payments.test_decide(current_setting('qapda.p1')::uuid, true);
reset role;
do $$ declare o uuid := current_setting('qapda.r1')::uuid; pay bigint; brand bigint; e uuid; begin
  select pay_paise into pay from orders.b2b_orders where id = o;
  select sum(qty * brand_rate_paise) into brand from orders.line_skus x join orders.sub_orders s on s.id = x.sub_order_id where s.order_id = o;
  assert (select status from orders.b2b_orders where id = o) = 'placed' and (select status from orders.sub_orders where order_id = o) = 'placed', 'released to the brand';
  select id into e from ledger.journal_entries where idempotency_key = 'refill:' || o;
  assert (select sum(paise) from ledger.journal_lines where entry_id = e and side = 'debit' and account_id = (select id from ledger.accounts where org_id is null and kind = 'escrow_cash')) = pay, 'QAPDA holds the payment';
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id where l.entry_id = e and a.kind = 'stock_clearing') = brand, 'brand cost';
  assert coalesce((select sum(case when side = 'credit' then paise else -paise end) from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id
          where l.entry_id = e and a.kind = 'qapda_b2b_margin'), 0) = pay - brand, 'QAPDA share = pay − brand (negative = QAPDA funds the gap)';
  perform payments.capture(current_setting('qapda.p1')::uuid, 'again');
  assert (select count(*) from ledger.journal_entries where kind = 'refill_paid') = 1, 'posted once';
  raise notice 'ok: paid refill goes to the brand; refill_paid posts once: QAPDA holds the money, brand cost and QAPDA share recorded';
end $$;

-- The shop cancels the paid refill before packing: stock back, money back to its balance.
set role authenticated;
do $$ declare o uuid := current_setting('qapda.r1')::uuid; m int := (select stock from catalog.skus where code = 'CLN-BXT-WHT-M'); begin
  perform orders.cancel_my_order(o, 'Changed my mind');
  assert (select stock from catalog.skus where code = 'CLN-BXT-WHT-M') = m + 4, 'stock back';
  raise notice 'ok: a paid refill cancelled before packing returns the stock';
end $$;
reset role;
do $$ declare o uuid := current_setting('qapda.r1')::uuid; pay bigint := (select pay_paise from orders.b2b_orders where id = current_setting('qapda.r1')::uuid); begin
  assert (select paise from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id join ledger.journal_entries e on e.id = l.entry_id
          where e.kind = 'refill_cancelled' and a.kind = 'franchisee_payable' and l.side = 'credit') = pay, 'money back to the shop''s balance';
  assert (select sum(case when side = 'credit' then paise else -paise end) from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id
          join ledger.journal_entries e on e.id = l.entry_id where e.kind in ('refill_paid', 'refill_cancelled') and a.kind = 'stock_clearing') = 0, 'brand cost undone';
  raise notice 'ok: cancelling a paid refill posts refill_cancelled: the money goes to the shop''s balance';
end $$;

-- Balance: pay from the balance with QAPDA; refused when not enough. Unpaid refill cancelled: payment closed.
set role authenticated;
do $$ declare r jsonb; bal bigint := (orders.refill_room('10000000-0000-0000-0000-00000000000f') ->> 'balance_paise')::bigint; begin
  r := orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(1), 'balance');
  assert r ->> 'status' = 'placed', 'paid from the balance at once';
  assert (orders.refill_room('10000000-0000-0000-0000-00000000000f') ->> 'balance_paise')::bigint = bal - (r ->> 'pay_paise')::bigint, 'balance reduced';
  begin perform orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(5), 'balance'); raise exception 'FAIL: balance too small';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like '%not enough%', sqlerrm; end;
  r := orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(1), 'card');
  perform orders.cancel_my_order((r ->> 'order')::uuid, 'no');
  begin perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true); raise exception 'FAIL: paid a cancelled refill';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: the balance pays at once (refused when too small); a cancelled unpaid refill can no longer be paid';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  begin perform orders.refill_room('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: other shop saw F''s room';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform orders.place_refill('10000000-0000-0000-0000-00000000000f', pg_temp.box(1), 'upi'); raise exception 'FAIL: refill for another shop';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: another shop can neither see F''s limit nor refill for F';
end $$;
reset role;
