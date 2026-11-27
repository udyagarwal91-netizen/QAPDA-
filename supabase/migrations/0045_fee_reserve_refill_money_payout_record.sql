-- 0045 Fixes from the review of 0038 / 0039 / 0043 / 0044 (docs/reviews/money-review-pr2.md, findings G1–G3). Additive.
-- MONEY CODE: needs its own fresh review before merge (CLAUDE.md rule 8). No new kind of entry.
--
-- G1: refill money "left over" was worked out as stock clearing − brand cost of refill pieces the shop holds. Stock clearing
--     also holds the money of refill pieces that are paid but not yet delivered, so a replacement piece closing at day 30
--     spent that money; when the undelivered refill pieces closed later, stock clearing went negative (QAPDA paid the
--     brand) and the fee kept money it should have paid, which an exit refund could then hand out.
--     Now the left-over is counted exactly: the brand cost of refill pieces the brand accepted in a Replace return
--     (orders.returns.refill_left_paise), less what day-30 closes have already used (settle.refill_money_uses).
-- G2: the fee reserve covered only pieces already received. Fee-funded goods ordered or on the way (first stock not yet
--     delivered, an upgrade order, a replacement order) were not reserved, so a due recovery could take fee money their
--     brands are owed at day 30; the shortfall then came back as a new due. The reserve now also counts fee-funded goods
--     ordered and not yet dispatched, and pieces dispatched but not yet received.
-- G3: "Mark paid" refused a started payout when the balance had dropped meanwhile (a day-30 fee shortfall, reverse
--     freight, a customer return pickup), although the bank transfer had already been made. Now a started payout is
--     always recorded; a balance that goes below zero becomes a due on the next weekly run, as any debt does.
--     The second-approval rule is enforced when the payout is started (0044), before the money moves.

-- ---------------------------------------------------------------------------------------------------------
-- G1: left-over refill money, counted exactly.
alter table orders.returns add column refill_left_paise bigint not null default 0;   -- Replace: brand cost of accepted refill pieces

create table settle.refill_money_uses (
  id         bigint generated always as identity primary key,
  day30_run  uuid not null,
  org_id     uuid not null references identity.organisations(id),
  paise      bigint not null check (paise > 0),
  created_at timestamptz not null default now()
);
alter table settle.refill_money_uses enable row level security;
create policy refill_money_uses_visible on settle.refill_money_uses for select to authenticated using (identity.is_qapda_staff());
grant select on settle.refill_money_uses to authenticated;
grant all on settle.refill_money_uses to service_role;

create or replace function orders.refill_left(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(refill_left_paise), 0)::bigint from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'
$$;

create or replace function settle.refill_money_free(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select greatest(least(
           orders.refill_left(shop) - coalesce((select sum(paise) from settle.refill_money_uses where org_id = shop), 0),
           ledger.balance(shop, 'stock_clearing')), 0)::bigint
$$;

-- Backfill: Replace returns inspected before this migration (origin box = the last pack before the inspection).
update orders.returns r set refill_left_paise = coalesce((
    select sum((orders.piece_cost(
             (select e.box_serial::text from inventory.scan_events e where e.piece_serial = p.serial and e.action = 'pack' and e.scanned_at <= r.inspected_at order by e.id desc limit 1),
             p.sku_id) ->> 'brand_rate_paise')::bigint)
      from inventory.pieces p
     where p.serial = any (r.accepted)
       and orders.piece_cost((select e.box_serial::text from inventory.scan_events e where e.piece_serial = p.serial and e.action = 'pack' and e.scanned_at <= r.inspected_at order by e.id desc limit 1), p.sku_id) ->> 'kind' = 'refill'), 0)
 where r.purpose = 'replace' and r.status = 'inspected';
insert into settle.refill_money_uses (day30_run, org_id, paise)
  select split_part(e.idempotency_key, ':', 2)::uuid, a.org_id, l.paise
    from ledger.journal_entries e join ledger.journal_lines l on l.entry_id = e.id join ledger.accounts a on a.id = l.account_id
   where e.kind = 'piece_day30_close' and e.idempotency_key like 'day30:%:replace' and a.kind = 'stock_clearing' and l.side = 'debit';

-- ---------------------------------------------------------------------------------------------------------
-- G2: fee-funded goods ordered or on the way are reserved too.
create or replace function inventory.unreceived_in_boxes(boxes text[]) returns table (serial text, sku_id uuid, box text)
language sql stable security definer set search_path = '' as $$
  select p.serial::text, p.sku_id, p.box_serial::text from inventory.pieces p where p.box_serial = any (boxes) and p.status in ('packed', 'dispatched')
$$;

create or replace function orders.fee_goods_not_received(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce((select sum(s.total_brand_paise) from orders.sub_orders s join orders.b2b_orders o on o.id = s.order_id
                    where s.franchisee_id = shop and o.kind <> 'refill' and s.status in ('awaiting_payment', 'placed', 'packing')), 0)
       + coalesce((select sum((orders.piece_cost(u.box, u.sku_id) ->> 'brand_rate_paise')::bigint)
                     from inventory.unreceived_in_boxes(array(
                            select pb.box_serial::text from orders.packed_boxes pb join orders.sub_orders s on s.id = pb.sub_order_id
                              join orders.b2b_orders o on o.id = s.order_id
                             where s.franchisee_id = shop and o.kind <> 'refill' and s.status = 'dispatched' and pb.unpacked_at is null)) u), 0)
$$;

create or replace function settle.fee_reserved(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select (coalesce(sum((c ->> 'brand_rate_paise')::bigint), 0) + orders.fee_goods_not_received(shop))::bigint
    from inventory.open_pieces(shop) p cross join lateral (select orders.piece_cost(p.origin_box, p.sku_id) c) x
   where c ->> 'kind' <> 'refill'
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Day-30 close (as 0038), recording the left-over refill money each replacement group uses (G1).
create or replace function settle.run_day30(at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare g record; n int := 0; total bigint := 0; run uuid := gen_random_uuid(); from_clear bigint; from_fee bigint; from_shop bigint; lines jsonb;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the day-30 close'; end if;
  perform pg_advisory_xact_lock(hashtext('settle.run_day30'));   -- one run at a time (0034)
  for g in
    select q.* from (
      select d.brand_id, d.holder_id, (orders.piece_cost(d.origin_box, d.sku_id) ->> 'kind') kind,
             sum((orders.piece_cost(d.origin_box, d.sku_id) ->> 'brand_rate_paise')::bigint) amt, array_agg(d.serial) serials
        from inventory.pieces_due_day30(at) d group by 1, 2, 3) q
     order by q.holder_id, q.kind = 'refill' desc, q.brand_id, q.kind
  loop
    perform pg_advisory_xact_lock(hashtext('shop-balance:' || g.holder_id));
    if g.kind = 'refill' then
      from_clear := g.amt; from_fee := 0;
    else
      from_clear := case when g.kind = 'replace' then least(g.amt, settle.refill_money_free(g.holder_id)) else 0 end;
      from_fee := least(g.amt - from_clear, greatest(ledger.balance(g.holder_id, 'franchisee_fee_held'), 0));
    end if;
    from_shop := g.amt - from_clear - from_fee;
    lines := jsonb_build_array(jsonb_build_object('org_id', g.brand_id, 'account', 'brand_payable', 'side', 'credit', 'paise', g.amt));
    if from_clear > 0 then lines := lines || jsonb_build_object('org_id', g.holder_id, 'account', 'stock_clearing', 'side', 'debit', 'paise', from_clear); end if;
    if from_fee > 0 then lines := lines || jsonb_build_object('org_id', g.holder_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', from_fee); end if;
    if from_shop > 0 then lines := lines || jsonb_build_object('org_id', g.holder_id, 'account', 'franchisee_payable', 'side', 'debit', 'paise', from_shop); end if;
    perform ledger.post_entry('piece_day30_close', 'day30:' || run || ':' || g.brand_id || ':' || g.holder_id || ':' || g.kind, at, null,
      array_length(g.serials, 1) || ' piece(s) past day 30' || case when from_shop > 0 then ' — fee short, charged to the shop' else '' end, lines);
    if g.kind = 'replace' and from_clear > 0 then
      insert into settle.refill_money_uses (day30_run, org_id, paise) values (run, g.holder_id, from_clear);
    end if;
    perform inventory.close_pieces(g.serials, at);
    n := n + array_length(g.serials, 1); total := total + g.amt;
  end loop;
  insert into settle.day30_runs (id, run_at, run_by, pieces, brand_paise) values (run, at, auth.uid(), n, total);
  return jsonb_build_object('pieces', n, 'brand_paise', total);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- The brand inspects a return box (as 0038). Replace: the brand cost of accepted refill pieces is recorded as
-- left-over refill money for the replacement pieces (G1).
create or replace function orders.inspect_return(ret uuid, found_pieces text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r orders.returns; res jsonb; fs text[] := array(select upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(found_pieces, '{}')) x);
        refund bigint := 0; fee_mrp bigint := 0; fee_refund bigint := 0; refill_pay bigint := 0; refill_brand bigint := 0; c record; k jsonb; mrp bigint; lines jsonb;
begin
  select * into r from orders.returns where id = ret for update;
  if r.id is null or not identity.can_act(r.brand_id, array['brand_owner', 'packing']) then raise exception 'Return not found'; end if;
  if r.status <> 'sent' then raise exception 'This return is %', r.status; end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || r.org_id));
  for c in select o.serial, o.sku_id, o.origin_box from inventory.pieces_origin(array(select x from unnest(r.pieces) x where x = any (fs))) o loop
    k := orders.piece_cost(c.origin_box, c.sku_id);
    mrp := (select mrp_paise from catalog.skus where id = c.sku_id);
    if k ->> 'kind' = 'refill' and k ->> 'refill_price_paise' is not null then
      refill_pay := refill_pay + (k ->> 'refill_price_paise')::bigint; refill_brand := refill_brand + (k ->> 'brand_rate_paise')::bigint;
    else
      fee_mrp := fee_mrp + mrp;
    end if;
  end loop;
  res := inventory.receive_return_box(r.box_serial, r.brand_id, fs);
  if r.purpose = 'exit' then
    fee_refund := least(fee_mrp / 2, settle.fee_free(r.org_id));
    if fee_refund > 0 then
      perform ledger.post_entry('fee_refund', 'return-refund:' || ret, now(), null, 'Exit refund, return box ' || r.box_serial, jsonb_build_array(
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', fee_refund),
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', fee_refund)));
    end if;
    if refill_pay > 0 then
      lines := jsonb_build_array(
        jsonb_build_object('org_id', r.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', refill_pay),
        jsonb_build_object('org_id', r.org_id, 'account', 'stock_clearing', 'side', 'debit', 'paise', refill_brand));
      if refill_pay > refill_brand then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'debit', 'paise', refill_pay - refill_brand);
      elsif refill_pay < refill_brand then lines := lines || jsonb_build_object('org_id', null, 'account', 'qapda_b2b_margin', 'side', 'credit', 'paise', refill_brand - refill_pay);
      end if;
      perform ledger.post_entry('reversal', 'return-refill:' || ret, now(), null, 'Refill pieces returned on exit, box ' || r.box_serial, lines);
    end if;
    refund := fee_refund + refill_pay;
  end if;
  update orders.returns set status = 'inspected', inspected_by = auth.uid(), inspected_at = now(),
    accepted = array(select jsonb_array_elements_text(res -> 'found')), missing = array(select jsonb_array_elements_text(res -> 'missing')),
    accepted_mrp = (res ->> 'found_mrp')::bigint, refund_paise = refund,
    refill_left_paise = case when r.purpose = 'replace' then refill_brand else 0 end where id = ret;
  if jsonb_array_length(res -> 'missing') > 0 then
    insert into orders.discrepancies (kind, return_id, org_id, franchisee_id, reported_by_org, box_serials, pieces, note, raised_by)
      values ('return_missing', ret, r.brand_id, r.org_id, r.brand_id, array[r.box_serial], array(select jsonb_array_elements_text(res -> 'missing')),
              'Pieces missing from a return box', auth.uid());
  end if;
  perform identity.audit(r.brand_id, 'return_inspected', 'orders.returns:' || ret, null,
    res || jsonb_build_object('refund_paise', refund, 'fee_refund_paise', fee_refund, 'refill_refund_paise', refill_pay,
                              'refill_left_paise', case when r.purpose = 'replace' then refill_brand else 0 end));
  return res || jsonb_build_object('refund_paise', refund, 'fee_refund_paise', fee_refund, 'refill_refund_paise', refill_pay, 'purpose', r.purpose);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- G3: a started payout is always recorded — the bank transfer has been made.
create or replace function settle.mark_paid(statement uuid, ref text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; bal bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can record payouts'; end if;
  if coalesce(trim(ref), '') = '' then raise exception 'Enter the bank reference (UTR) of the payout'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status = 'open' then raise exception 'Press "Start payout" before making the bank transfer'; end if;
  if s.status <> 'processing' then raise exception 'This payout is already %', s.status; end if;
  perform pg_advisory_xact_lock(hashtext('shop-balance:' || s.org_id));
  bal := ledger.balance(s.org_id, s.party || '_payable');
  perform ledger.post_entry('payout', 'payout:' || statement, now(), null, 'Payout ' || trim(ref), jsonb_build_array(
    jsonb_build_object('org_id', s.org_id, 'account', s.party || '_payable', 'side', 'debit', 'paise', s.amount_paise),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', s.amount_paise)));
  update settle.statements set status = 'paid', reference = trim(ref), settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_paid', 'settle.statements:' || statement, null,
    jsonb_build_object('amount_paise', s.amount_paise, 'ref', trim(ref), 'approved_by', s.approved_by, 'started_by', s.started_by,
                       'balance_before_paise', bal, 'overdrawn_paise', greatest(s.amount_paise - bal, 0)));
end $$;

revoke execute on function orders.refill_left(uuid), inventory.unreceived_in_boxes(text[]), orders.fee_goods_not_received(uuid) from public;
grant execute on all functions in schema settle, orders, inventory to service_role;
