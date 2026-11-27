-- 0039 Before live money (money review S6, S7). Additive. MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8).
--  S6: an online order's rates (QAPDA's cut, the own-goods service charge, the rider's pay) are locked on the order when it is
--      placed (PRD 17.2: "Rates are locked on each order when it is placed"); a re-routed order takes the new shop's agreed cut.
--  S7: a payout above the approval threshold needs a second QAPDA staff member to approve it before it is marked paid
--      (PRD 20.5, 23). Threshold is a setting, default ₹50,000 (decision 0029).

-- ---------------------------------------------------------------------------------------------------------
alter table b2c.orders add column cut_bps integer;
alter table b2c.orders add column service_bps integer;
alter table b2c.orders add column rider_paise bigint;

create or replace function b2c.lock_rates() returns trigger
language plpgsql security definer set search_path = '' as $$
declare t jsonb := b2c.terms();
begin
  if tg_op = 'INSERT' or (new.shop_id is distinct from old.shop_id and new.status in ('awaiting_payment', 'placed')) then
    new.cut_bps := coalesce((select online_cut_bps from b2c.shop_profiles where org_id = new.shop_id), (t ->> 'online_cut_bps')::int);
    new.service_bps := coalesce((t ->> 'own_service_bps')::int, 500);
    new.rider_paise := (t ->> 'rider_paise')::bigint;
  end if;
  return new;
end $$;
create trigger orders_lock_rates before insert or update of shop_id on b2c.orders for each row execute function b2c.lock_rates();

-- Settlement uses the locked rates (otherwise as 0038).
create or replace function b2c.settle_due(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; t jsonb := b2c.terms(); kept bigint; kept_own bigint; kept_mrp bigint; cut_bps bigint; cut bigint; svc bigint; rider bigint; n int := 0; lines jsonb; shop bigint;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can settle online orders'; end if;
  for o in select * from b2c.orders x where x.status in ('delivered', 'returned') and x.completed_at is null
             and x.delivered_at <= at - make_interval(hours => (t ->> 'return_hours')::int)
             and not exists (select 1 from b2c.returns r where r.order_id = x.id and r.status in ('requested', 'approved', 'picked_up')) for update loop
    kept := o.items_paise - o.returned_paise;
    kept_own := coalesce((select sum(price_paise) from b2c.order_lines where order_id = o.id and own_item_id is not null and returned is null), 0);
    kept_mrp := coalesce((select sum(coalesce(mrp_paise, price_paise)) from b2c.order_lines where order_id = o.id and sku_id is not null and returned is null), 0);
    -- Rates locked on the order when it was placed (PRD 17.2); older orders fall back to today's rates.
    cut_bps := coalesce(o.cut_bps, (select online_cut_bps from b2c.shop_profiles where org_id = o.shop_id), (t ->> 'online_cut_bps')::bigint);
    cut := (kept - kept_own) - (kept_mrp - (kept_mrp * cut_bps + 5000) / 10000);                     -- may be negative: QAPDA funds the offer
    svc := (kept_own * coalesce(o.service_bps, (t ->> 'own_service_bps')::bigint, 500) + 5000) / 10000;          -- own goods: service charge
    shop := kept - cut - svc;                                                                       -- QAPDA pays the gateway fee (0027)
    lines := jsonb_build_array();
    if kept > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', kept); end if;
    if cut > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'credit', 'paise', cut);
    elsif cut < 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_online_cut', 'side', 'debit', 'paise', -cut); end if;
    if svc > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_service_charge', 'side', 'credit', 'paise', svc); end if;
    if shop > 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', shop);
    elsif shop < 0 then lines := lines || jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', -shop);
    end if;
    if jsonb_array_length(lines) >= 2 then perform ledger.post_entry('online_sale', 'b2c-sale:' || o.id, at, null, 'Online sale', lines); end if;
    if o.delivery_by = 'own' and o.delivery_fee_paise > 0 then
      perform ledger.post_entry('delivery_fee', 'b2c-delivery:' || o.id, at, null, 'Delivery fee — own boy', jsonb_build_array(
        jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.delivery_fee_paise),
        jsonb_build_object('org_id', o.shop_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', o.delivery_fee_paise)));
    elsif o.delivery_by = 'qapda' then
      rider := coalesce(o.rider_paise, (t ->> 'rider_paise')::bigint);
      lines := jsonb_build_array(jsonb_build_object('org_id', o.rider_org, 'account', 'rider_payable', 'side', 'credit', 'paise', rider));
      if o.delivery_fee_paise > 0 then lines := lines || jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', 'debit', 'paise', o.delivery_fee_paise); end if;
      if o.delivery_fee_paise > rider then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_delivery', 'side', 'credit', 'paise', o.delivery_fee_paise - rider);
      elsif o.delivery_fee_paise < rider then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_delivery', 'side', 'debit', 'paise', rider - o.delivery_fee_paise);
      end if;
      if rider > 0 then perform ledger.post_entry('delivery_fee', 'b2c-delivery:' || o.id, at, null, 'Delivery — QAPDA fleet', lines); end if;
    end if;
    update b2c.orders set status = case when status = 'returned' then 'returned' else 'completed' end, completed_at = at where id = o.id;
    n := n + 1;
  end loop;
  return n;
end $$;


-- ---------------------------------------------------------------------------------------------------------
-- S7: second approval for large payouts.
alter table settle.statements add column approved_by uuid;
alter table settle.statements add column approved_at timestamptz;

create or replace function settle.approval_threshold() returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce((select (value ->> 'paise')::bigint from config.settings where key = 'payout_approval'), 5000000)
$$;
create or replace function settle.set_approval_threshold(paise bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare old jsonb;
begin
  if not exists (select 1 from identity.my_active_memberships() a where a.role = 'qapda_admin') then raise exception 'Only a QAPDA admin can change the payout approval threshold'; end if;
  if paise is null or paise < 0 or paise > 100000000000 then raise exception 'Enter an amount in paise'; end if;
  select value into old from config.settings where key = 'payout_approval';
  insert into config.settings (key, value, updated_by) values ('payout_approval', jsonb_build_object('paise', paise), auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  perform identity.audit(null, 'setting_change', 'config.settings:payout_approval', old, jsonb_build_object('paise', paise));
end $$;

-- The first staff member approves; a different one then pays (marks paid with the bank reference).
create or replace function settle.approve_payout(statement uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can approve payouts'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status <> 'open' then raise exception 'This payout is already %', s.status; end if;
  if s.approved_by is not null then raise exception 'Already approved'; end if;
  update settle.statements set approved_by = auth.uid(), approved_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_approved', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise));
end $$;

create or replace function settle.mark_paid(statement uuid, ref text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can record payouts'; end if;
  if coalesce(trim(ref), '') = '' then raise exception 'Enter the bank reference (UTR) of the payout'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status <> 'open' then raise exception 'This payout is already %', s.status; end if;
  if s.amount_paise > settle.approval_threshold() then
    if s.approved_by is null then raise exception 'Payouts above % need a second approval first', '₹' || to_char(settle.approval_threshold() / 100.0, 'FM99,99,99,990'); end if;
    if s.approved_by = auth.uid() then raise exception 'A different staff member must pay a payout you approved'; end if;
  end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));   -- same lock as orders.place_refill (0035)
  if ledger.balance(s.org_id, s.party || '_payable') < s.amount_paise then
    raise exception 'The balance has dropped since this statement was made — do not pay it; cancel it and run the settlement again';
  end if;
  perform ledger.post_entry('payout', 'payout:' || statement, now(), null, 'Payout ' || trim(ref), jsonb_build_array(
    jsonb_build_object('org_id', s.org_id, 'account', s.party || '_payable', 'side', 'debit', 'paise', s.amount_paise),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', s.amount_paise)));
  update settle.statements set status = 'paid', reference = trim(ref), settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_paid', 'settle.statements:' || statement, null,
    jsonb_build_object('amount_paise', s.amount_paise, 'ref', trim(ref), 'approved_by', s.approved_by));
end $$;

revoke execute on function b2c.lock_rates() from public;
grant execute on function settle.approve_payout(uuid), settle.set_approval_threshold(bigint), settle.approval_threshold() to authenticated;
grant execute on all functions in schema settle, b2c to service_role;
