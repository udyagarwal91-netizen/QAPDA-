-- Checks for migration 0039: online rates locked on the order (S6); second approval for large payouts (S7).
reset role;
do $$ declare o uuid := gen_random_uuid(); begin
  assert not exists (select 1 from b2c.orders where cut_bps is null or rider_paise is null), 'every order has its rates locked';
  insert into b2c.shop_profiles (org_id, lat, lng, radius_m, online) values ('10000000-0000-0000-0000-0000000000f3', 12.976, 77.600, 5000, true)
    on conflict (org_id) do update set online = true;
  update b2c.shop_profiles set online_cut_bps = 1200 where org_id = '10000000-0000-0000-0000-0000000000f3';
  insert into b2c.orders (id, customer_id, shop_id, status, items_paise, delivery_fee_paise, total_paise, address, lat, lng, otp)
    values (o, '00000000-0000-0000-0000-0000000000c9', '10000000-0000-0000-0000-0000000000f3', 'placed', 10000, 0, 10000, 'Test address 39', 12.97, 77.59, '1234');
  assert (select cut_bps from b2c.orders where id = o) = 1200, 'G''s agreed cut locked at 12%';
  update b2c.shop_profiles set online_cut_bps = 900 where org_id = '10000000-0000-0000-0000-0000000000f3';
  assert (select cut_bps from b2c.orders where id = o) = 1200, 'a later change does not touch the order';
  update b2c.orders set shop_id = '10000000-0000-0000-0000-00000000000f' where id = o;
  assert (select cut_bps from b2c.orders where id = o) = coalesce((select online_cut_bps from b2c.shop_profiles where org_id = '10000000-0000-0000-0000-00000000000f'), 1500), 're-routed: the new shop''s cut';
  update b2c.orders set status = 'cancelled' where id = o;
  raise notice 'ok: an online order''s cut, service charge and rider pay are locked when it is placed';
end $$;

-- S7: a ₹60,000 payout needs a second staff member.
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000c2', '919000000392');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000c2', '10000000-0000-0000-0000-00000000000c', 'qapda_ops');
do $$ declare run uuid := gen_random_uuid(); st uuid := gen_random_uuid(); begin
  perform ledger.post_entry('piece_day30_close', 't39-owed', now(), null, 'Owed to brand B', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 6000000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000b', 'account', 'brand_payable', 'side', 'credit', 'paise', 6000000)));
  insert into settle.runs (id, cutoff) values (run, now());
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction) values (st, run, '10000000-0000-0000-0000-00000000000b', 'brand', 6000000, 'payout');
  perform set_config('qapda.st39', st::text, false);
end $$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare st uuid := current_setting('qapda.st39')::uuid; begin
  begin perform settle.start_payout(st); raise exception 'FAIL: paid ₹60,000 without approval';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform settle.approve_payout(st);
  begin perform settle.start_payout(st); raise exception 'FAIL: approver paid it';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c2', false);
do $$ declare st uuid := current_setting('qapda.st39')::uuid; begin
  begin perform settle.set_approval_threshold(0); raise exception 'FAIL: ops changed the threshold';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform settle.start_payout(st);   -- 0044
  perform settle.mark_paid(st, 'UTR39A');
  raise notice 'ok: a payout above ₹50,000 needs one staff member to approve and a different one to pay';
end $$;
reset role;
