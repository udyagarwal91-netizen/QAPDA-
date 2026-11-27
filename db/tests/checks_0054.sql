-- Checks for migration 0054 (money review of 0051 / 0052 / 0053): M1 and P1.
reset role;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-00000000054a', '919000000454');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-00000000054a', 'franchisee', 'Shop M54', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-00000000054a', '10000000-0000-0000-0000-00000000054a', 'franchisee_owner');
do $$ declare m uuid := (select id from catalog.skus where code = 'CLN-BXT-WHT-M'); begin
  perform ledger.post_entry('franchisee_fee_paid', 't54-fee', now(), null, 'Fee', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 30000),
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000054a', 'account', 'franchisee_fee_held', 'side', 'credit', 'paise', 30000)));
  insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
    ('T54SLOW001', '10000000-0000-0000-0000-00000000000a', m, '10000000-0000-0000-0000-00000000054a', 'received', now()),
    ('T54KEEP001', '10000000-0000-0000-0000-00000000000a', m, '10000000-0000-0000-0000-00000000054a', 'received', now());
end $$;
-- Fee ₹300, two ₹120 pieces; one accepted for Replace.
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000054a', false);
do $$ declare r jsonb; begin
  r := orders.pack_returns('10000000-0000-0000-0000-00000000054a', array['T54SLOW001'], 'replace');
  perform set_config('qapda.ret54', r -> 0 ->> 'return', false);
  perform orders.send_return((r -> 0 ->> 'return')::uuid);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select orders.inspect_return(current_setting('qapda.ret54')::uuid, array['T54SLOW001']) is not null as inspected;
-- M1: the shop packs a Refund box (not sent yet) and a ₹180 due is recovered meanwhile.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000054a', false);
select set_config('qapda.exit54', orders.pack_returns('10000000-0000-0000-0000-00000000054a', array['T54KEEP001'], 'exit') -> 0 ->> 'return', false) is not null as packed;
reset role;
do $$ begin
  assert orders.unspent_fee_credit('10000000-0000-0000-0000-00000000054a') = 12000, 'a packed exit box does not release the credit yet';
  perform ledger.post_entry('reversal', 't54-debt', now(), null, 'test debt', jsonb_build_array(
    jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000054a', 'account', 'franchisee_payable', 'side', 'debit', 'paise', 18000),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', 18000)));
  insert into settle.statements (id, run_id, org_id, party, amount_paise, direction, due_by)
    values ('54000000-0000-0000-0000-000000000001', (select id from settle.runs order by id limit 1), '10000000-0000-0000-0000-00000000054a',
            'franchisee', 18000, 'due', now() - interval '1 minute');
end $$;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert settle.recover_due('54000000-0000-0000-0000-000000000001') = 6000, 'M1: only ₹60 recovered while the exit box is packed';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000054a', false);
select orders.cancel_return(current_setting('qapda.exit54')::uuid);
reset role;
do $$ begin
  assert settle.fee_reserved('10000000-0000-0000-0000-00000000054a') = 24000
     and ledger.balance('10000000-0000-0000-0000-00000000054a', 'franchisee_fee_held') = 24000, 'M1: the fee still covers both pieces after the box is cancelled';
  raise notice 'ok: a packed (not sent) Refund box keeps the Replace credit reserved; cancelling it leaves no gap (M1)';
end $$;
-- P1: a placement is never charged for a past day (it was not shown that day).
select set_config('request.jwt.claim.sub', '', false);
update config.feature_switches set enabled = true where key = 'engage.ads' and org_id is null;
do $$ declare c uuid := gen_random_uuid(); w bigint; o uuid := '10000000-0000-0000-0000-00000000000a'; begin
  update engage.ad_campaigns set status = 'ended' where product_id = '20000000-0000-0000-0000-0000000000a2' and status = 'active';
  perform ledger.post_entry('wallet_recharge', 'checks0054:' || gen_random_uuid(), now(), null, 'checks 0054', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', 100000),
    jsonb_build_object('org_id', o, 'account', 'wallet', 'side', 'credit', 'paise', 100000)));
  insert into engage.ad_campaigns (id, org_id, product_id, placement, days, day_rate_paise, created_at)
    values (c, o, '20000000-0000-0000-0000-0000000000a2', 'both', 5, 20000, now() - interval '3 days');
  w := ledger.balance(o, 'wallet');
  assert engage.bill_ads(engage.today() - 1) = 0, 'job for a past day charges nothing';
  assert not engage.charge_ad_day(c, engage.today() - 2), 'past day not charged';
  assert ledger.balance(o, 'wallet') = w and (select status from engage.ad_campaigns where id = c) = 'active', 'nothing taken, not paused';
  assert engage.charge_ad_day(c, engage.today()), 'today is charged';
  assert ledger.balance(o, 'wallet') = w - 20000, 'one day taken from the wallet';
  update engage.ad_campaigns set status = 'ended' where id = c;
  raise notice 'ok: only today is charged, never a past day the placement was not shown (P1)';
end $$;
