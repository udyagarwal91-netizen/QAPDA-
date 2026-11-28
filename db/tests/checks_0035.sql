-- Checks for migration 0035: money review fixes S3, S4, S5, A1, A2.
reset role;
do $$ begin
  -- S3: every captured wallet / refill / due payment has its gateway fee booked once.
  assert not exists (select 1 from payments.payments p where p.status = 'captured' and p.purpose in ('refill', 'due', 'wallet') and coalesce(p.fee_paise, 0) > 0
                       and (select count(*) from ledger.journal_entries e where e.idempotency_key = 'gw-fee:' || p.id) <> 1), 'gateway fee booked once per payment';
  assert exists (select 1 from payments.payments where status = 'captured' and purpose = 'wallet'), 'a wallet payment was captured in these checks';
  -- S4: a cancelled paid order refunds the full total out of escrow and leaves the gateway fee as QAPDA's cost.
  assert not exists (select 1 from ledger.journal_entries e join ledger.journal_lines l on l.entry_id = e.id join ledger.accounts a on a.id = l.account_id
                      where e.idempotency_key like 'b2c-refund:%' and a.kind = 'gateway_fees'), 'refund does not touch gateway fees';
  -- S5: the unlocked inner steps cannot be called from the apps.
  assert not has_function_privilege('authenticated', 'orders.place_refill_unlocked(uuid, jsonb, text)', 'execute'), 'inner refill closed';
  assert not has_function_privilege('authenticated', 'orders.place_refill_like_unlocked(uuid, jsonb, text)', 'execute'), 'inner refill-like closed';
  assert has_function_privilege('authenticated', 'orders.place_refill(uuid, jsonb, text)', 'execute'), 'refill still open';
  raise notice 'ok: gateway fees booked; refunds leave the fee with QAPDA; balance spending runs one at a time';
end $$;

select set_config('qapda.m32', (select id from catalog.skus where code = 'CLN-BXT-WHT-M')::text, false);
-- A1: a home shop that times out keeps its referral share on the order.
insert into b2c.territories (org_id, lat, lng, radius_m, city_type) values ('10000000-0000-0000-0000-00000000000f', 12.9716, 77.5946, 1500, 'metro');
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
  ('B2CTEST035', '10000000-0000-0000-0000-00000000000a', current_setting('qapda.m32')::uuid, '10000000-0000-0000-0000-00000000000f', 'received', now());
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
do $$ declare r jsonb; begin
  r := b2c.place_order(jsonb_build_array(jsonb_build_object('sku_id', current_setting('qapda.m32'), 'qty', 1)), '12 MG Road, Bengaluru', 12.9716, 77.5946, 'upi');
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  perform set_config('qapda.o35', r ->> 'order', false);
end $$;
reset role;
select set_config('request.jwt.claim.sub', '', false);
do $$ declare o uuid := current_setting('qapda.o35')::uuid; begin
  assert (select home_shop_id from b2c.orders where id = o) = '10000000-0000-0000-0000-00000000000f', 'F is the home shop';
  perform b2c.expire_offers(now() + interval '6 minutes');
  assert (select shop_id from b2c.orders where id = o) = '10000000-0000-0000-0000-0000000000f3', 'moved to G';
  assert (select home_shop_id from b2c.orders where id = o) = '10000000-0000-0000-0000-00000000000f', 'F stays the home shop (PRD 19.6)';
  raise notice 'ok: a home shop that missed the order keeps its referral share (PRD 19.6, pending Param)';
end $$;

-- A2: once G accepts, a decline is refused.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ declare o uuid := current_setting('qapda.o35')::uuid; begin
  perform b2c.accept(o);
  begin perform b2c.decline(o, 'Too late'); raise exception 'FAIL: declined an accepted order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: an accepted order cannot be declined';
end $$;
reset role;
delete from b2c.territories where org_id = '10000000-0000-0000-0000-00000000000f';
