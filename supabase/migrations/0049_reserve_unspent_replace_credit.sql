-- 0049 Fee reserved for Replace credit not yet spent (money review "Second review of 0047", finding K1; Param chose A,
-- 27 Nov 2026 — decision 0035). Additive. MONEY CODE: needs a fresh review before merge (CLAUDE.md rule 8). Posts no entry.
--
-- K1: when fee-funded slow pieces were accepted back for Replace, they left the reserve at once, but the replacement is
--     ordered later. In between, their brand cost showed as free fee and a due recovery could take it; when the
--     replacement reached day 30 the fee was short and the shortfall came back as a due. Now:
--       - each Replace return records the brand cost of its fee-funded pieces (orders.returns.fee_left_paise);
--       - that money stays reserved until replacement orders use it (replacements use left-over refill money first,
--         as day 30 does — 0045/0047), and is released when the shop starts an exit or has exited (decision 0034 §3:
--         unused credit is not refunded; the fee then pays only what the exit rules say).

alter table orders.returns add column fee_left_paise bigint not null default 0;   -- Replace: brand cost of accepted fee-funded pieces

-- Backfill: accepted brand cost of past Replace returns, less the refill part already recorded (0045).
update orders.returns r set fee_left_paise = greatest(coalesce((
    select sum(k.brand_rate_paise) from unnest(r.accepted) x join inventory.pieces p on p.serial = x join catalog.skus k on k.id = p.sku_id), 0)
    - r.refill_left_paise, 0)
 where r.purpose = 'replace' and r.status = 'inspected';

-- Fee-funded Replace credit not yet spent on replacement orders (brand cost), unless the shop is leaving.
create or replace function orders.unspent_fee_credit(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select case
    when exists (select 1 from orders.returns where org_id = shop and purpose = 'exit')
      or (select status from identity.organisations where id = shop) = 'exited' then 0
    else greatest(
      coalesce((select sum(fee_left_paise) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0)
      - greatest(coalesce((select sum(s.total_brand_paise) from orders.sub_orders s join orders.b2b_orders o on o.id = s.order_id
                            where s.franchisee_id = shop and o.kind = 'replace' and s.status <> 'cancelled'), 0)
                 - coalesce((select sum(refill_left_paise) from orders.returns where org_id = shop and purpose = 'replace' and status = 'inspected'), 0), 0),
      0) end::bigint
$$;

-- The reserve adds unspent fee-funded Replace credit (otherwise as 0047).
create or replace function settle.fee_reserved(shop uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  with g as (
    select c ->> 'kind' kind, (c ->> 'brand_rate_paise')::bigint paise
      from inventory.open_pieces(shop) p cross join lateral (select orders.piece_cost(p.origin_box, p.sku_id) c) x
     where c ->> 'kind' <> 'refill'
    union all
    select kind, paise from orders.fee_goods_not_received_by_kind(shop))
  select (coalesce(sum(paise) filter (where kind <> 'replace'), 0)
        + greatest(coalesce(sum(paise) filter (where kind = 'replace'), 0) - settle.refill_money_free(shop), 0)
        + orders.unspent_fee_credit(shop))::bigint
    from g
$$;

-- Inspection records the fee-funded part of a Replace return (otherwise as 0045).
create or replace function orders.inspect_return(ret uuid, found_pieces text[]) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r orders.returns; res jsonb; fs text[] := array(select upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(found_pieces, '{}')) x);
        refund bigint := 0; fee_mrp bigint := 0; fee_refund bigint := 0; refill_pay bigint := 0; refill_brand bigint := 0; fee_brand bigint := 0; c record; k jsonb; mrp bigint; lines jsonb;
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
      fee_mrp := fee_mrp + mrp; fee_brand := fee_brand + (k ->> 'brand_rate_paise')::bigint;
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
    refill_left_paise = case when r.purpose = 'replace' then refill_brand else 0 end,
    fee_left_paise = case when r.purpose = 'replace' then fee_brand else 0 end where id = ret;
  if jsonb_array_length(res -> 'missing') > 0 then
    insert into orders.discrepancies (kind, return_id, org_id, franchisee_id, reported_by_org, box_serials, pieces, note, raised_by)
      values ('return_missing', ret, r.brand_id, r.org_id, r.brand_id, array[r.box_serial], array(select jsonb_array_elements_text(res -> 'missing')),
              'Pieces missing from a return box', auth.uid());
  end if;
  perform identity.audit(r.brand_id, 'return_inspected', 'orders.returns:' || ret, null,
    res || jsonb_build_object('refund_paise', refund, 'fee_refund_paise', fee_refund, 'refill_refund_paise', refill_pay,
                              'refill_left_paise', case when r.purpose = 'replace' then refill_brand else 0 end,
                              'fee_left_paise', case when r.purpose = 'replace' then fee_brand else 0 end));
  return res || jsonb_build_object('refund_paise', refund, 'fee_refund_paise', fee_refund, 'refill_refund_paise', refill_pay, 'purpose', r.purpose);
end $$;

revoke execute on function orders.unspent_fee_credit(uuid) from public;
grant execute on function orders.unspent_fee_credit(uuid) to service_role;
grant execute on all functions in schema orders, settle to service_role;
