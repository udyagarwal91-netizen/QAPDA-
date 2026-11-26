-- 0022 Day-30 close and the weekly settlement (PRD 17.1, 18.1, 20.1–20.5; decision 0017). Additive.
-- MONEY CODE: `piece_day30_close`, `payout`, `due_collected`, `due_recovered_from_fee` (core/ledger postings.ts,
-- settlement.ts). Needs a separate fresh review before merge (CLAUDE.md rule 8).
--
-- Day 30 (daily job): every piece still with a shop 30 days after it was received is no longer returnable; its brand is
-- owed the full brand rate locked on the order. First-order and replacement pieces are paid out of the shop's fee;
-- refilled pieces out of the refill payment (stock clearing).
-- Weekly run: one statement per brand and shop from their balances with QAPDA up to the cutoff. Positive → QAPDA pays
-- (marked paid with the bank reference until RazorpayX payouts are connected). A shop's negative balance is a due: pay by
-- UPI within 3 days (through the gateway), else QAPDA recovers it from the fee and Refill stays blocked meanwhile.

-- ---------------------------------------------------------------------------------------------------------
-- Ledger: balances of all party accounts up to a cutoff (for the weekly run).
create or replace function ledger.party_balances(cutoff timestamptz) returns table (org_id uuid, kind text, balance_paise bigint)
language sql stable security definer set search_path = '' as $$
  select a.org_id, a.kind, coalesce(sum(case when l.side = 'credit' then l.paise else -l.paise end), 0)::bigint
    from ledger.accounts a join ledger.journal_lines l on l.account_id = a.id join ledger.journal_entries e on e.id = l.entry_id
   where a.kind in ('brand_payable', 'franchisee_payable', 'rider_payable') and a.org_id is not null and e.occurred_at <= cutoff
   group by a.org_id, a.kind
$$;
revoke execute on function ledger.party_balances(timestamptz) from public;
grant execute on function ledger.party_balances(timestamptz) to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Inventory: pieces reaching day 30, and closing them.
create or replace function inventory.pieces_due_day30(at timestamptz) returns table (serial text, brand_id uuid, holder_id uuid, sku_id uuid, origin_box text)
language sql stable security definer set search_path = '' as $$
  select p.serial::text, p.org_id, p.holder_org_id, p.sku_id,
         (select e.box_serial::text from inventory.scan_events e where e.piece_serial = p.serial and e.action = 'pack' order by e.id desc limit 1)
    from inventory.pieces p
   where p.holder_org_id is not null and p.closed_at is null and p.received_at is not null
     and p.received_at <= at - interval '30 days' and p.status in ('received', 'sold')
   order by p.serial
$$;

create or replace function inventory.close_pieces(serials text[], at timestamptz) returns void
language sql security definer set search_path = '' as $$
  update inventory.pieces set closed_at = at, status = case when status = 'received' then 'closed' else status end where serial = any (serials)
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Orders: where a piece came from — the kind of order and the brand rate locked on it.
create or replace function orders.piece_origin(box text, sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select jsonb_build_object('kind', o.kind, 'brand_rate_paise', x.brand_rate_paise)
       from orders.packed_boxes pb join orders.sub_orders s on s.id = pb.sub_order_id join orders.b2b_orders o on o.id = s.order_id
       join orders.line_skus x on x.sub_order_id = s.id and x.sku_id = sku
      where pb.box_serial = box limit 1),
    jsonb_build_object('kind', 'first', 'brand_rate_paise', (select brand_rate_paise from catalog.skus where id = sku)))
$$;

-- ---------------------------------------------------------------------------------------------------------
create schema if not exists settle;
grant usage on schema settle to authenticated, service_role;

create table settle.day30_runs (
  id          uuid primary key default gen_random_uuid(),
  run_at      timestamptz not null default now(),
  run_by      uuid,
  pieces      integer not null,
  brand_paise bigint not null
);
create table settle.runs (
  id          uuid primary key default gen_random_uuid(),
  cutoff      timestamptz not null,
  created_by  uuid,
  created_at  timestamptz not null default now()
);
create table settle.statements (
  id           uuid primary key default gen_random_uuid(),
  run_id       uuid not null references settle.runs(id),
  org_id       uuid not null references identity.organisations(id),
  party        text not null check (party in ('brand', 'franchisee', 'rider')),
  amount_paise bigint not null check (amount_paise > 0),
  direction    text not null check (direction in ('payout', 'due')),       -- payout: QAPDA pays; due: the shop pays
  due_by       timestamptz,
  status       text not null default 'open' check (status in ('open', 'paid', 'collected', 'recovered', 'part_recovered')),
  reference    text,                                                        -- bank UTR / payout id
  settled_by   uuid,
  settled_at   timestamptz,
  payment_id   uuid,
  recovered_paise bigint,
  unique (run_id, org_id, party)
);
create index statements_org on settle.statements (org_id, run_id);
alter table settle.day30_runs enable row level security;
alter table settle.runs enable row level security;
alter table settle.statements enable row level security;
create policy day30_visible on settle.day30_runs for select to authenticated using (identity.is_qapda_staff());
create policy runs_visible on settle.runs for select to authenticated using (true);
create policy statements_visible on settle.statements for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on settle.day30_runs, settle.runs, settle.statements to authenticated;
grant all on all tables in schema settle to service_role;

-- Day-30 close. Run daily by the scheduler (no login) or by QAPDA staff. One entry per brand × shop × source.
create or replace function settle.run_day30(at timestamptz default now()) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare g record; n int := 0; total bigint := 0; run uuid := gen_random_uuid();
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the day-30 close'; end if;
  for g in
    select d.brand_id, d.holder_id, case when (orders.piece_origin(d.origin_box, d.sku_id) ->> 'kind') = 'refill' then 'refill' else 'fee' end src,
           sum((orders.piece_origin(d.origin_box, d.sku_id) ->> 'brand_rate_paise')::bigint) amt, array_agg(d.serial) serials
      from inventory.pieces_due_day30(at) d group by 1, 2, 3
  loop
    -- core/ledger pieceDay30Close: debit the fee held (first stock) or stock clearing (refill); credit the brand.
    perform ledger.post_entry('piece_day30_close', 'day30:' || run || ':' || g.brand_id || ':' || g.holder_id || ':' || g.src, at, null,
      array_length(g.serials, 1) || ' piece(s) past day 30', jsonb_build_array(
        jsonb_build_object('org_id', g.holder_id, 'account', case g.src when 'refill' then 'stock_clearing' else 'franchisee_fee_held' end, 'side', 'debit', 'paise', g.amt),
        jsonb_build_object('org_id', g.brand_id, 'account', 'brand_payable', 'side', 'credit', 'paise', g.amt)));
    perform inventory.close_pieces(g.serials, at);
    n := n + array_length(g.serials, 1); total := total + g.amt;
  end loop;
  insert into settle.day30_runs (id, run_at, run_by, pieces, brand_paise) values (run, at, auth.uid(), n, total);
  return jsonb_build_object('pieces', n, 'brand_paise', total);
end $$;

-- Weekly run (QAPDA staff): statements from balances up to the cutoff (core/ledger planWeeklySettlement).
create or replace function settle.run_week(cutoff timestamptz default now()) returns uuid
language plpgsql security definer set search_path = '' as $$
declare r uuid; b record;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run the settlement'; end if;
  insert into settle.runs (cutoff, created_by) values (cutoff, auth.uid()) returning id into r;
  for b in select * from ledger.party_balances(cutoff) where balance_paise <> 0 order by kind, org_id loop
    if b.balance_paise > 0 then
      insert into settle.statements (run_id, org_id, party, amount_paise, direction)
        values (r, b.org_id, replace(b.kind, '_payable', ''), b.balance_paise, 'payout');
    elsif b.kind = 'franchisee_payable' then
      insert into settle.statements (run_id, org_id, party, amount_paise, direction, due_by)
        values (r, b.org_id, 'franchisee', -b.balance_paise, 'due', cutoff + interval '3 days');
    end if;
  end loop;
  perform identity.audit(null, 'settlement_run', 'settle.runs:' || r, null, jsonb_build_object('cutoff', cutoff,
    'statements', (select count(*) from settle.statements where run_id = r)));
  return r;
end $$;

-- QAPDA paid a payout (bank transfer now; RazorpayX later sends the same confirmation). Posts `payout`.
create or replace function settle.mark_paid(statement uuid, ref text) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can record payouts'; end if;
  if coalesce(trim(ref), '') = '' then raise exception 'Enter the bank reference (UTR) of the payout'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'payout' then raise exception 'Payout not found'; end if;
  if s.status <> 'open' then raise exception 'This payout is already %', s.status; end if;
  perform ledger.post_entry('payout', 'payout:' || statement, now(), null, 'Payout ' || trim(ref), jsonb_build_array(
    jsonb_build_object('org_id', s.org_id, 'account', s.party || '_payable', 'side', 'debit', 'paise', s.amount_paise),
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'credit', 'paise', s.amount_paise)));
  update settle.statements set status = 'paid', reference = trim(ref), settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'payout_paid', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise, 'ref', trim(ref)));
end $$;

-- The shop pays its due through the gateway (UPI / card).
create or replace function settle.pay_due(statement uuid, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; p jsonb;
begin
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' or not identity.can_act(s.org_id, array['franchisee_owner']) then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if pay_method not in ('upi', 'card') then raise exception 'Choose UPI or card'; end if;
  if s.payment_id is not null then perform payments.void_if_open(s.payment_id, 'Replaced by a new payment'); end if;
  p := payments.start(s.org_id, 'due', statement, s.amount_paise, pay_method);
  update settle.statements set payment_id = (p ->> 'id')::uuid where id = statement;
  return p;
end $$;

-- Gateway confirmed a due payment: posts `due_collected` (QAPDA receives; the shop is back to zero for that due).
create or replace function settle.due_paid(statement uuid, payment uuid, amount bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare s settle.statements;
begin
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.payment_id is distinct from payment then raise exception 'Due not found for this payment'; end if;
  perform ledger.post_entry('due_collected', 'due:' || statement, now(), null, 'Due paid by the shop', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', amount),
    jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', amount)));
  if s.status = 'open' then update settle.statements set status = 'collected', settled_at = now(), reference = 'gateway' where id = statement; end if;
end $$;

-- After the due date: QAPDA recovers an unpaid due from the fee (core/ledger recoverOverdueDue).
create or replace function settle.recover_due(statement uuid) returns bigint
language plpgsql security definer set search_path = '' as $$
declare s settle.statements; take bigint;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can recover dues'; end if;
  select * into s from settle.statements where id = statement for update;
  if s.id is null or s.direction <> 'due' then raise exception 'Due not found'; end if;
  if s.status <> 'open' then raise exception 'This due is already %', s.status; end if;
  if now() <= s.due_by then raise exception 'The shop has until % to pay', to_char(s.due_by at time zone 'Asia/Kolkata', 'DD Mon YYYY HH24:MI'); end if;
  take := least(s.amount_paise, greatest(ledger.balance(s.org_id, 'franchisee_fee_held'), 0));
  if take > 0 then
    perform ledger.post_entry('due_recovered_from_fee', 'recover:' || statement, now(), null, 'Due recovered from the fee', jsonb_build_array(
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_fee_held', 'side', 'debit', 'paise', take),
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', take)));
  end if;
  update settle.statements set status = case when take = s.amount_paise then 'recovered' else 'part_recovered' end, recovered_paise = take,
    settled_by = auth.uid(), settled_at = now() where id = statement;
  perform identity.audit(s.org_id, 'due_recovered', 'settle.statements:' || statement, null, jsonb_build_object('amount_paise', s.amount_paise, 'recovered', take));
  return take;
end $$;

-- Refill is blocked while a shop has a due past its date (PRD 20.4).
create or replace function settle.refill_blocked(shop uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from settle.statements where org_id = shop and direction = 'due' and status in ('open', 'part_recovered') and due_by < now())
     and ledger.balance(shop, 'franchisee_payable') < 0
$$;

-- What the party sees: balance now (positive = QAPDA owes it).
create or replace function settle.my_balance(org uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare k text := (select case kind when 'brand' then 'brand_payable' when 'franchisee' then 'franchisee_payable' end from identity.organisations where id = org);
begin
  if not (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a where a.org_id = org
          and a.role in ('brand_owner', 'accounts', 'franchisee_owner'))) then raise exception 'Not allowed'; end if;
  return jsonb_build_object('balance_paise', ledger.balance(org, k), 'fee_held_paise', ledger.balance(org, 'franchisee_fee_held'),
    'refill_blocked', settle.refill_blocked(org));
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Payments: dues are a purpose too; capture hands over to settle.
alter table payments.payments drop constraint payments_purpose_check;
alter table payments.payments add constraint payments_purpose_check check (purpose in ('pos_sale', 'refill', 'due'));

create or replace function payments.capture(payment uuid, gateway_payment text) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments; fee bigint;
begin
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status = 'captured' then return; end if;
  if p.status <> 'created' then raise exception 'This payment already %', p.status; end if;
  fee := ((p.amount_paise * coalesce((payments.gateway() ->> 'fee_bps')::bigint, 200)) + 5000) / 10000;
  update payments.payments set status = 'captured', gateway_payment_id = gateway_payment, fee_paise = fee, decided_at = now() where id = payment;
  if p.purpose = 'pos_sale' then perform pos.payment_captured(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'refill' then perform orders.refill_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'due' then perform settle.due_paid(p.ref_id, payment, p.amount_paise);
  end if;
end $$;

-- Replaces 0020: refill is refused while the shop has an overdue due (PRD 20.4).
create or replace function orders.place_refill(franchisee uuid, lines jsonb, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  room jsonb; total bigint := 0; pay bigint := 0; ord uuid; sub uuid; line uuid; l jsonb; unit jsonb; brand uuid; tier uuid;
  problem text; c record; boxes int; box_mrp bigint; sub_ids jsonb := '{}'::jsonb; pieces int; taken jsonb; box_contents jsonb; rp jsonb; p jsonb;
begin
  if not config.switch_on('orders.refill') then raise exception 'Refill is not open yet'; end if;
  if not identity.can_act(franchisee, array['franchisee_owner']) then raise exception 'Only the owner of an approved shop can refill'; end if;
  if pay_method not in ('upi', 'card', 'balance') then raise exception 'Choose UPI, card or your QAPDA balance'; end if;
  room := orders.refill_room(franchisee);
  if settle.refill_blocked(franchisee) then raise exception 'Refill is blocked until your overdue amount with QAPDA is paid (My money)'; end if;
  if not (room ->> 'first_done')::boolean then raise exception 'Place your first order first'; end if;
  if exists (select 1 from orders.b2b_orders where org_id = franchisee and status = 'awaiting_payment') then
    raise exception 'A refill is waiting for payment — pay or cancel it first';
  end if;
  if jsonb_typeof(lines) <> 'array' or jsonb_array_length(lines) = 0 then raise exception 'The cart is empty'; end if;
  tier := (room ->> 'tier_id')::uuid;
  perform catalog.lock_skus(array(select (c2 ->> 'sku_id')::uuid from jsonb_array_elements(lines) x, jsonb_array_elements(x -> 'contents') c2));
  insert into orders.b2b_orders (org_id, kind, status, total_mrp_paise, limit_paise, placed_by, pay_method)
    values (franchisee, 'refill', 'awaiting_payment', 1, (room ->> 'limit_paise')::bigint, auth.uid(), pay_method) returning id into ord;

  for l in select * from jsonb_array_elements(lines) loop
    unit := catalog.unit_for_order((l ->> 'unit_id')::uuid);
    if unit is null or not (unit ->> 'available')::boolean then raise exception 'A product in your cart is no longer available'; end if;
    brand := (unit ->> 'brand_id')::uuid;
    boxes := (l ->> 'boxes')::int;
    if boxes is null or boxes <= 0 then raise exception '%: number of boxes must be at least 1', unit ->> 'code'; end if;
    problem := catalog.box_problem((unit ->> 'unit_id')::uuid, l -> 'contents');
    if problem is not null then raise exception '% (%): %', unit ->> 'product_name', unit ->> 'code', problem; end if;
    if not sub_ids ? brand::text then
      insert into orders.sub_orders (order_id, org_id, franchisee_id, status, total_mrp_paise, total_brand_paise, pieces)
        values (ord, brand, franchisee, 'awaiting_payment', 0, 0, 0) returning id into sub;
      sub_ids := sub_ids || jsonb_build_object(brand::text, sub);
    end if;
    sub := (sub_ids ->> brand::text)::uuid;
    box_mrp := catalog.box_mrp(l -> 'contents');
    select coalesce(sum((x ->> 'qty')::int), 0) into pieces from jsonb_array_elements(l -> 'contents') x;
    insert into orders.order_lines (sub_order_id, org_id, unit_id, unit_code, unit_name, product_id, product_name, boxes, pieces_per_box,
                                    contents, box_mrp_paise, line_mrp_paise)
      values (sub, brand, (unit ->> 'unit_id')::uuid, unit ->> 'code', unit ->> 'name', (unit ->> 'product_id')::uuid, unit ->> 'product_name',
              boxes, pieces, '[]'::jsonb, box_mrp, box_mrp * boxes) returning id into line;
    box_contents := '[]'::jsonb;
    for c in select (x ->> 'sku_id')::uuid sku, sum((x ->> 'qty')::int) qty from jsonb_array_elements(l -> 'contents') x group by 1 loop
      taken := catalog.take_stock(c.sku, (c.qty * boxes)::int);
      rp := catalog.refill_price(c.sku, franchisee, tier);
      insert into orders.line_skus (line_id, sub_order_id, org_id, sku_id, sku_code, qty, mrp_paise, brand_rate_paise, margin_bps, margin_scope, refill_price_paise)
        values (line, sub, brand, c.sku, taken ->> 'code', c.qty * boxes, (taken ->> 'mrp_paise')::bigint, (taken ->> 'brand_rate_paise')::bigint,
                (rp ->> 'margin_bps')::int, rp ->> 'margin_scope', (rp ->> 'refill_price_paise')::bigint);
      box_contents := box_contents || jsonb_build_object('sku_id', c.sku, 'code', taken ->> 'code', 'colour', taken ->> 'colour', 'size', taken ->> 'size', 'qty', c.qty);
      pay := pay + c.qty * boxes * (rp ->> 'refill_price_paise')::bigint;
    end loop;
    update orders.order_lines set contents = box_contents where id = line;
    total := total + box_mrp * boxes;
  end loop;

  if total > (room ->> 'free_paise')::bigint then
    raise exception 'This refill is % at MRP; you have % free in your limit (limit − stock on your shelf − goods on the way)',
      '₹' || to_char(total / 100.0, 'FM99,99,99,990.00'), '₹' || to_char((room ->> 'free_paise')::bigint / 100.0, 'FM99,99,99,990.00');
  end if;
  update orders.b2b_orders set total_mrp_paise = total, pay_paise = pay where id = ord;
  update orders.sub_orders s set
    total_mrp_paise = (select coalesce(sum(qty * mrp_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    total_brand_paise = (select coalesce(sum(qty * brand_rate_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    total_pay_paise = (select coalesce(sum(qty * refill_price_paise), 0) from orders.line_skus x where x.sub_order_id = s.id),
    pieces = (select coalesce(sum(qty), 0) from orders.line_skus x where x.sub_order_id = s.id)
  where s.order_id = ord;
  perform identity.audit(franchisee, 'refill_placed', 'orders.b2b_orders:' || ord, null,
    jsonb_build_object('total_mrp_paise', total, 'pay_paise', pay, 'method', pay_method));
  if pay_method = 'balance' then
    if (room ->> 'balance_paise')::bigint < pay then
      raise exception 'Your QAPDA balance is % — not enough for %', '₹' || to_char((room ->> 'balance_paise')::bigint / 100.0, 'FM99,99,99,990.00'),
        '₹' || to_char(pay / 100.0, 'FM99,99,99,990.00');
    end if;
    perform orders.refill_paid(ord, null, pay);
    return jsonb_build_object('order', ord, 'status', 'placed', 'pay_paise', pay, 'total_mrp_paise', total);
  end if;
  p := payments.start(franchisee, 'refill', ord, pay, pay_method);
  update orders.b2b_orders set payment_id = (p ->> 'id')::uuid where id = ord;
  return jsonb_build_object('order', ord, 'status', 'awaiting_payment', 'pay_paise', pay, 'total_mrp_paise', total, 'payment', p);
end $$;

revoke execute on function inventory.pieces_due_day30(timestamptz), inventory.close_pieces(text[], timestamptz), orders.piece_origin(text, uuid),
  settle.run_day30(timestamptz), settle.run_week(timestamptz), settle.mark_paid(uuid, text), settle.pay_due(uuid, text), settle.due_paid(uuid, uuid, bigint),
  settle.recover_due(uuid), settle.refill_blocked(uuid), settle.my_balance(uuid) from public;
grant execute on function settle.run_day30(timestamptz), settle.run_week(timestamptz), settle.mark_paid(uuid, text), settle.pay_due(uuid, text),
  settle.recover_due(uuid), settle.my_balance(uuid) to authenticated;
grant execute on all functions in schema settle, inventory, orders, payments to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('settle.statements', null, false, 'Brand Panel / Store OS: balance and weekly statements; Admin: day-30 close and settlement runs');

-- Daily day-30 close at 00:35 IST where the scheduler is available (Supabase: pg_cron).
do $$ begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('qapda-day30-close', '5 19 * * *', 'select settle.run_day30()');
  end if;
exception when others then raise notice 'Scheduler not set up here: %', sqlerrm;
end $$;
