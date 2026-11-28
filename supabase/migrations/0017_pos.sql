-- 0017 Shop POS (PRD 19.3, 17.1, 20.2) and the payment gateway layer (Razorpay; a test stand-in until it is connected).
-- Additive. MONEY CODE: a QAPDA UPI / card sale posts `pos_digital_payment` to the ledger (core/ledger postings.ts) —
-- needs a separate fresh review before merge (CLAUDE.md rule 8). Cash sales post nothing (PRD 20.2).
--
-- A sale: the cashier scans consignment pieces the shop holds; each rings up at QAPDA's price (MRP until QAPDA price
-- rules exist) worked out here, never typed. Optional customer mobile. Payment: cash (sale completes at once) or UPI /
-- card through the gateway (the sale completes when the gateway confirms the money). A GST invoice is issued in the
-- shop's name from its own numbered series. Returns follow the shop's policy: pieces go back to stock, a credit note is
-- issued, and the shop refunds the customer in cash (decision 0012).

-- ---------------------------------------------------------------------------------------------------------
-- Ledger fix: the balance check runs at commit as whoever posted. Row-level security hid QAPDA's own lines from a
-- shop, so a balanced entry posted during a shop's action looked unbalanced. The check now always sees every line.
alter function ledger.check_balanced() security definer set search_path = '';

-- Ledger: one function posts a balanced entry, once per idempotency key (other modules never write ledger tables).
create or replace function ledger.post_entry(entry_kind text, key text, occurred timestamptz, order_ref uuid, entry_note text, lines jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare e uuid; l jsonb; acc uuid;
begin
  select id into e from ledger.journal_entries where idempotency_key = key;
  if e is not null then return e; end if;
  insert into ledger.journal_entries (kind, occurred_at, idempotency_key, order_id, note)
    values (entry_kind, occurred, key, order_ref, entry_note) returning id into e;
  for l in select * from jsonb_array_elements(lines) loop
    insert into ledger.accounts (org_id, kind) values ((l ->> 'org_id')::uuid, l ->> 'account') on conflict (org_id, kind) do nothing;
    select id into acc from ledger.accounts where org_id is not distinct from (l ->> 'org_id')::uuid and kind = l ->> 'account';
    insert into ledger.journal_lines (entry_id, account_id, side, paise) values (e, acc, l ->> 'side', (l ->> 'paise')::bigint);
  end loop;
  return e;
end $$;
revoke execute on function ledger.post_entry(text, text, timestamptz, uuid, text, jsonb) from public;
grant execute on function ledger.post_entry(text, text, timestamptz, uuid, text, jsonb) to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Settings: which gateway takes payments ('mock' = test stand-in, 'razorpay' = live) and its fee (PRD 20.3 example: 2%).
create or replace function config.set_setting(setting_key text, setting_value jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare old jsonb;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change settings'; end if;
  if setting_key not in ('qapda_bank_account', 'payment_gateway') then raise exception 'Unknown setting'; end if;
  if setting_key = 'qapda_bank_account' and not (setting_value ? 'account_name' and setting_value ? 'account_number' and setting_value ? 'ifsc') then
    raise exception 'Bank details need account name, account number and IFSC';
  end if;
  if setting_key = 'payment_gateway' and not (setting_value ->> 'mode' in ('mock', 'razorpay', 'off')
       and (setting_value ->> 'fee_bps') ~ '^[0-9]{1,4}$' and (setting_value ->> 'fee_bps')::int <= 1000) then
    raise exception 'Gateway needs mode (mock, razorpay or off) and a fee between 0 and 10%%';
  end if;
  select value into old from config.settings where key = setting_key;
  insert into config.settings (key, value, updated_by) values (setting_key, setting_value, auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  perform identity.audit(null, 'setting_change', 'config.settings:' || setting_key, old, setting_value);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Catalog: what the counter needs to know about a SKU. The price is QAPDA's (MRP for now, PRD 17.3).
create or replace function catalog.sku_sale_info(sku uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', s.id, 'code', s.code, 'brand_id', s.org_id, 'label', concat_ws(' · ', p.name, s.colour, s.size),
                            'hsn', p.hsn, 'gst_bps', p.gst_bps, 'mrp_paise', s.mrp_paise, 'price_paise', s.mrp_paise)
    from catalog.skus s join catalog.products p on p.id = s.product_id where s.id = sku
$$;
revoke execute on function catalog.sku_sale_info(uuid) from public;
grant execute on function catalog.sku_sale_info(uuid) to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Inventory: pieces leave and come back through these only.
-- A piece the shop can sell: held by the shop, received (or past day 30, still on its shelf).
create or replace function inventory.piece_for_sale(shop uuid, piece text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare p inventory.pieces;
begin
  select * into p from inventory.pieces where serial = piece;
  if p.serial is null then return jsonb_build_object('ok', false, 'reason', 'This code is not a QAPDA piece'); end if;
  if p.holder_org_id is distinct from shop then return jsonb_build_object('ok', false, 'reason', 'This piece is not in your stock'); end if;
  if p.status = 'sold' then return jsonb_build_object('ok', false, 'reason', 'This piece is already sold'); end if;
  if p.status not in ('received', 'closed') then return jsonb_build_object('ok', false, 'reason', 'This piece cannot be sold (' || p.status || ')'); end if;
  return jsonb_build_object('ok', true, 'serial', p.serial, 'sku_id', p.sku_id, 'status', p.status);
end $$;

create or replace function inventory.mark_sold(shop uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from inventory.pieces where serial = any (serials) order by serial for update;
  if (select count(*) from inventory.pieces where serial = any (serials) and holder_org_id = shop and status in ('received', 'closed'))
     <> coalesce(array_length(serials, 1), 0) then
    raise exception 'A piece in this bill is no longer in your stock';
  end if;
  insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    select serial, shop, auth.uid(), 'pos_sale', 'accepted', status, 'store-os', now() from inventory.pieces where serial = any (serials);
  update inventory.pieces set status = 'sold' where serial = any (serials);
end $$;

-- A sold piece comes back to the shelf (POS return): back to the status it had before the sale.
create or replace function inventory.unsell(shop uuid, serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select count(*) from inventory.pieces where serial = any (serials) and holder_org_id = shop and status = 'sold')
     <> coalesce(array_length(serials, 1), 0) then
    raise exception 'A piece in this return is not a sold piece of yours';
  end if;
  update inventory.pieces p set status = coalesce((select e.reason from inventory.scan_events e where e.piece_serial = p.serial and e.action = 'pos_sale'
                                                     and e.reason in ('received', 'closed') order by e.id desc limit 1), 'received')
    where serial = any (serials);
  insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, device_id, scanned_at)
    select x, shop, auth.uid(), 'customer_return', 'accepted', 'store-os', now() from unnest(serials) x;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Payments: one row per gateway payment. Captured only by the gateway's confirmation (or the test stand-in).
create schema if not exists payments;
create table payments.payments (
  id                  uuid primary key default gen_random_uuid(),
  org_id              uuid not null references identity.organisations(id),   -- the shop the money is for
  purpose             text not null check (purpose in ('pos_sale')),
  ref_id              uuid not null,                                         -- e.g. the POS sale
  amount_paise        bigint not null check (amount_paise > 0),
  method              text not null check (method in ('upi', 'card')),
  gateway             text not null check (gateway in ('mock', 'razorpay')),
  gateway_order_id    text not null unique,
  gateway_payment_id  text unique,
  status              text not null default 'created' check (status in ('created', 'captured', 'failed')),
  fee_paise           bigint check (fee_paise >= 0),
  created_by          uuid,
  created_at          timestamptz not null default now(),
  decided_at          timestamptz,
  failure_reason      text
);
create index payments_ref on payments.payments (ref_id);
alter table payments.payments enable row level security;
create policy payments_visible on payments.payments for select to authenticated
  using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant usage on schema payments to authenticated, service_role;
grant select on payments.payments to authenticated;
grant all on payments.payments to service_role;

create or replace function payments.gateway() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select value from config.settings where key = 'payment_gateway'), '{"mode": "off", "fee_bps": 200}'::jsonb)
$$;

-- Start a gateway payment (called by the module that owns the purpose). Returns the payment row as jsonb.
create or replace function payments.start(org uuid, pay_purpose text, ref uuid, amount bigint, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare g jsonb := payments.gateway(); p payments.payments;
begin
  if g ->> 'mode' not in ('mock', 'razorpay') then raise exception 'UPI and card payments are not available yet — take cash'; end if;
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id, created_by)
    values (org, pay_purpose, ref, amount, pay_method, g ->> 'mode',
            case when g ->> 'mode' = 'mock' then 'order_test_' else 'order_pending_' end || replace(gen_random_uuid()::text, '-', ''), auth.uid())
    returning * into p;
  return to_jsonb(p) || jsonb_build_object('test_mode', g ->> 'mode' = 'mock');
end $$;

-- The gateway confirmed the money. Production: called by the Razorpay webhook (signature checked, service role).
create or replace function payments.capture(payment uuid, gateway_payment text) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments; fee bigint;
begin
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status = 'captured' then return; end if;   -- a repeated confirmation changes nothing
  if p.status <> 'created' then raise exception 'This payment already %', p.status; end if;
  fee := ((p.amount_paise * coalesce((payments.gateway() ->> 'fee_bps')::bigint, 200)) + 5000) / 10000;   -- core/ledger pctOf
  update payments.payments set status = 'captured', gateway_payment_id = gateway_payment, fee_paise = fee, decided_at = now() where id = payment;
  if p.purpose = 'pos_sale' then perform pos.payment_captured(p.ref_id, payment, p.amount_paise, fee); end if;
end $$;

create or replace function payments.fail(payment uuid, reason text) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status <> 'created' then raise exception 'This payment already %', p.status; end if;
  update payments.payments set status = 'failed', decided_at = now(), failure_reason = coalesce(reason, 'failed') where id = payment;
end $$;

-- Test stand-in for the gateway: only while the gateway is in 'mock' mode (QA). Lets the shop's screen play
-- "customer paid" or "payment failed". Refused once QAPDA switches to the live gateway.
create or replace function payments.test_decide(payment uuid, paid boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  if payments.gateway() ->> 'mode' <> 'mock' then raise exception 'Test payments are switched off'; end if;
  select * into p from payments.payments where id = payment;
  if p.id is null or p.gateway <> 'mock' or not identity.can_act(p.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Payment not found'; end if;
  if paid then perform payments.capture(payment, 'pay_test_' || replace(gen_random_uuid()::text, '-', ''));
  else perform payments.fail(payment, 'Test: customer''s payment failed'); end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- POS
create schema if not exists pos;

create table pos.customers (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references identity.organisations(id),
  phone       text not null check (phone ~ '^91[6-9][0-9]{9}$'),
  first_at    timestamptz not null default now(),
  last_at     timestamptz not null default now(),
  visits      integer not null default 1,
  unique (org_id, phone)
);

-- Invoice and credit note numbers: one gap-free series per shop, kind and financial year (April–March).
create table pos.number_series (
  org_id   uuid not null references identity.organisations(id),
  kind     text not null check (kind in ('INV', 'CN')),
  fy       text not null,
  last_no  integer not null default 0,
  primary key (org_id, kind, fy)
);

create table pos.sales (
  id              uuid primary key default gen_random_uuid(),
  org_id          uuid not null references identity.organisations(id),     -- the shop (seller)
  customer_id     uuid references pos.customers(id),
  method          text not null check (method in ('cash', 'upi', 'card')),
  status          text not null check (status in ('awaiting_payment', 'completed', 'cancelled')),
  total_paise     bigint not null check (total_paise > 0),
  taxable_paise   bigint not null,
  tax_paise       bigint not null,
  payment_id      uuid,
  invoice_no      text,
  seller          jsonb not null,           -- name, GSTIN, address at the time of sale (printed on the invoice)
  created_by      uuid not null,
  created_at      timestamptz not null default now(),
  completed_at    timestamptz,
  unique (org_id, invoice_no)
);
create index sales_shop_day on pos.sales (org_id, created_at desc);

create table pos.sale_lines (
  id             uuid primary key default gen_random_uuid(),
  sale_id        uuid not null references pos.sales(id),
  org_id         uuid not null references identity.organisations(id),
  piece_serial   text not null,
  sku_id         uuid not null,
  brand_id       uuid not null,
  label          text not null,
  hsn            text not null,
  gst_bps        integer not null,
  price_paise    bigint not null check (price_paise > 0),   -- GST included
  taxable_paise  bigint not null,
  cgst_paise     bigint not null,
  sgst_paise     bigint not null,
  return_id      uuid
);
create index sale_lines_sale on pos.sale_lines (sale_id);
create index sale_lines_piece on pos.sale_lines (piece_serial);

create table pos.returns (
  id               uuid primary key default gen_random_uuid(),
  sale_id          uuid not null references pos.sales(id),
  org_id           uuid not null references identity.organisations(id),
  credit_note_no   text not null,
  amount_paise     bigint not null check (amount_paise > 0),
  refund_method    text not null default 'cash' check (refund_method in ('cash')),
  reason           text,
  created_by       uuid not null,
  created_at       timestamptz not null default now(),
  unique (org_id, credit_note_no)
);

alter table pos.customers enable row level security;
alter table pos.number_series enable row level security;
alter table pos.sales enable row level security;
alter table pos.sale_lines enable row level security;
alter table pos.returns enable row level security;
create policy customers_visible on pos.customers for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy sales_visible on pos.sales for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy sale_lines_visible on pos.sale_lines for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy returns_visible on pos.returns for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant usage on schema pos to authenticated, service_role;
grant select on pos.customers, pos.sales, pos.sale_lines, pos.returns to authenticated;
grant all on all tables in schema pos to service_role;

-- Financial year label for India (April–March, IST): 2026-11-26 → '2627'.
create or replace function pos.fy(at timestamptz default now()) returns text
language sql stable set search_path = '' as $$
  select to_char(d, 'YY') || to_char(d + interval '1 year', 'YY')
    from (select (date_trunc('year', ((at at time zone 'Asia/Kolkata') - interval '3 months')))::date d) t
$$;

create or replace function pos.next_number(shop uuid, series text) returns text
language plpgsql security definer set search_path = '' as $$
declare f text := pos.fy(); n int;
begin
  insert into pos.number_series (org_id, kind, fy, last_no) values (shop, series, f, 1)
    on conflict (org_id, kind, fy) do update set last_no = pos.number_series.last_no + 1
    returning last_no into n;
  return series || '-' || f || '-' || lpad(n::text, 6, '0');   -- e.g. INV-2627-000001 (GST: at most 16 characters)
end $$;

-- GST inside a GST-inclusive price (core/pos gstSplit): taxable rounded half up; CGST takes the odd paisa.
create or replace function pos.gst_split(price bigint, gst_bps int) returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('taxable', t, 'cgst', (price - t + 1) / 2, 'sgst', (price - t) / 2)
    from (select (price * 20000 + (10000 + gst_bps)) / (2 * (10000 + gst_bps)) t) x
$$;

-- What a scanned piece rings up at (for the cart). The price is QAPDA's and cannot be changed at the counter.
create or replace function pos.ring_up(shop uuid, piece text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s text := upper(regexp_replace(coalesce(piece, ''), '[\s-]', '', 'g')); r jsonb;
begin
  if not config.switch_on('pos.sales') then raise exception 'The POS is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can sell'; end if;
  r := inventory.piece_for_sale(shop, s);
  if not (r ->> 'ok')::boolean then return r; end if;
  if exists (select 1 from pos.sale_lines l join pos.sales x on x.id = l.sale_id where l.piece_serial = s and x.status = 'awaiting_payment') then
    return jsonb_build_object('ok', false, 'reason', 'This piece is in a bill waiting for payment');
  end if;
  return jsonb_build_object('ok', true, 'serial', s) || (catalog.sku_sale_info((r ->> 'sku_id')::uuid) - 'brand_id' - 'mrp_paise');
end $$;

-- Make the bill. Cash completes at once (no money posts). UPI / card starts a gateway payment; the sale completes on capture.
create or replace function pos.create_sale(shop uuid, pieces text[], pay_method text, customer_phone text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(pieces, '{}')) x);
        sale uuid := gen_random_uuid(); cust uuid; x text; r jsonb; info jsonb; g jsonb; tot bigint := 0; tax bigint := 0; seller jsonb; pay jsonb;
        ph text := nullif(regexp_replace(coalesce(customer_phone, ''), '\D', '', 'g'), '');
begin
  if not config.switch_on('pos.sales') then raise exception 'The POS is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can sell'; end if;
  if coalesce(array_length(ps, 1), 0) = 0 then raise exception 'Scan at least one piece'; end if;
  if coalesce(array_length(pieces, 1), 0) <> array_length(ps, 1) then raise exception 'A piece was scanned twice'; end if;
  if array_length(ps, 1) > 200 then raise exception 'At most 200 pieces in one bill'; end if;
  if pay_method not in ('cash', 'upi', 'card') then raise exception 'Choose cash, UPI or card'; end if;
  if ph is not null then
    if length(ph) = 10 then ph := '91' || ph; end if;
    if ph !~ '^91[6-9][0-9]{9}$' then raise exception 'Customer mobile must be a 10-digit Indian mobile number'; end if;
    insert into pos.customers (org_id, phone) values (shop, ph)
      on conflict (org_id, phone) do update set last_at = now(), visits = pos.customers.visits + 1 returning id into cust;
  end if;
  select jsonb_build_object('name', coalesce(k.details ->> 'legal_name', o.name), 'trade_name', o.name, 'gstin', k.details ->> 'gstin',
                            'address', k.details ->> 'address', 'state_code', left(k.details ->> 'gstin', 2))
    into seller from identity.organisations o
    left join lateral (select details from identity.kyc_applications where org_id = o.id and status = 'approved' order by decided_at desc limit 1) k on true
   where o.id = shop;
  if seller ->> 'gstin' is null then raise exception 'Your GST number is missing — contact QAPDA'; end if;
  insert into pos.sales (id, org_id, customer_id, method, status, total_paise, taxable_paise, tax_paise, seller, created_by)
    values (sale, shop, cust, pay_method, 'awaiting_payment', 1, 0, 0, seller, auth.uid());
  foreach x in array ps loop
    r := pos.ring_up(shop, x);
    if not (r ->> 'ok')::boolean then raise exception '%: %', x, r ->> 'reason'; end if;
    info := catalog.sku_sale_info((r ->> 'id')::uuid);
    g := pos.gst_split((info ->> 'price_paise')::bigint, (info ->> 'gst_bps')::int);
    insert into pos.sale_lines (sale_id, org_id, piece_serial, sku_id, brand_id, label, hsn, gst_bps, price_paise, taxable_paise, cgst_paise, sgst_paise)
      values (sale, shop, x, (info ->> 'id')::uuid, (info ->> 'brand_id')::uuid, info ->> 'label', info ->> 'hsn', (info ->> 'gst_bps')::int,
              (info ->> 'price_paise')::bigint, (g ->> 'taxable')::bigint, (g ->> 'cgst')::bigint, (g ->> 'sgst')::bigint);
    tot := tot + (info ->> 'price_paise')::bigint;
    tax := tax + (g ->> 'cgst')::bigint + (g ->> 'sgst')::bigint;
  end loop;
  update pos.sales set total_paise = tot, tax_paise = tax, taxable_paise = tot - tax where id = sale;
  if pay_method = 'cash' then
    perform pos.complete_sale(sale);
    return jsonb_build_object('sale', sale, 'status', 'completed', 'total_paise', tot);
  end if;
  pay := payments.start(shop, 'pos_sale', sale, tot, pay_method);
  update pos.sales set payment_id = (pay ->> 'id')::uuid where id = sale;
  return jsonb_build_object('sale', sale, 'status', 'awaiting_payment', 'total_paise', tot, 'payment', pay);
end $$;

-- Completing a sale: pieces sold, invoice number issued. Internal.
create or replace function pos.complete_sale(sale uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s pos.sales;
begin
  select * into s from pos.sales where id = sale for update;
  if s.status <> 'awaiting_payment' then raise exception 'This bill is %', s.status; end if;
  perform inventory.mark_sold(s.org_id, array(select piece_serial from pos.sale_lines where sale_id = sale));
  update pos.sales set status = 'completed', completed_at = now(), invoice_no = pos.next_number(s.org_id, 'INV') where id = sale;
  perform identity.audit(s.org_id, 'pos_sale', 'pos.sales:' || sale, null, jsonb_build_object('total_paise', s.total_paise, 'method', s.method));
end $$;

-- The gateway confirmed a UPI / card payment for a sale: complete it and post the money (PRD 20.2:
-- "POS sale paid by QAPDA UPI / card — paid to the retailer less the gateway fee"; core/ledger posDigitalPayment).
create or replace function pos.payment_captured(sale uuid, payment uuid, amount bigint, fee bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare s pos.sales;
begin
  select * into s from pos.sales where id = sale for update;
  if s.id is null or s.payment_id is distinct from payment then raise exception 'Sale not found for this payment'; end if;
  if amount <> s.total_paise then raise exception 'Payment amount does not match the bill'; end if;
  if s.status = 'awaiting_payment' then perform pos.complete_sale(sale); end if;
  -- A payment for a bill that was cancelled meanwhile still posts: the money is the shop's (QAPDA staff follow up).
  perform ledger.post_entry('pos_digital_payment', 'pos:' || payment, now(), null, 'POS ' || s.method || ' sale',
    jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', amount - fee),
      jsonb_build_object('org_id', s.org_id, 'account', 'franchisee_payable', 'side', 'credit', 'paise', amount - fee)));
end $$;

-- Cancel a bill still waiting for payment (customer left, payment failed): the pieces are free to sell again.
create or replace function pos.cancel_sale(sale uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare s pos.sales;
begin
  select * into s from pos.sales where id = sale for update;
  if s.id is null or not identity.can_act(s.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Bill not found'; end if;
  if s.status <> 'awaiting_payment' then raise exception 'This bill is %', s.status; end if;
  if exists (select 1 from payments.payments where id = s.payment_id and status = 'captured') then raise exception 'This bill is already paid'; end if;
  update pos.sales set status = 'cancelled' where id = sale;
end $$;

-- A customer brings pieces back (shop's own policy). Pieces return to stock; a credit note is issued; the shop
-- refunds the customer in cash (decision 0012). No money posts.
create or replace function pos.return_pieces(sale uuid, pieces text[], reason text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s pos.sales; ps text[] := array(select distinct upper(regexp_replace(x, '[\s-]', '', 'g')) from unnest(coalesce(pieces, '{}')) x);
        amt bigint; rid uuid := gen_random_uuid(); cn text;
begin
  select * into s from pos.sales where id = sale for update;
  if s.id is null or not identity.can_act(s.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Bill not found'; end if;
  if s.status <> 'completed' then raise exception 'Only a completed bill can have returns'; end if;
  if coalesce(array_length(ps, 1), 0) = 0 then raise exception 'Choose the pieces coming back'; end if;
  if (select count(*) from pos.sale_lines where sale_id = sale and piece_serial = any (ps) and return_id is null) <> array_length(ps, 1) then
    raise exception 'A piece is not on this bill or was already returned';
  end if;
  select sum(price_paise) into amt from pos.sale_lines where sale_id = sale and piece_serial = any (ps);
  perform inventory.unsell(s.org_id, ps);
  cn := pos.next_number(s.org_id, 'CN');
  insert into pos.returns (id, sale_id, org_id, credit_note_no, amount_paise, reason, created_by)
    values (rid, sale, s.org_id, cn, amt, nullif(trim(reason), ''), auth.uid());
  update pos.sale_lines set return_id = rid where sale_id = sale and piece_serial = any (ps);
  perform identity.audit(s.org_id, 'pos_return', 'pos.sales:' || sale, null, jsonb_build_object('credit_note', cn, 'amount_paise', amt, 'pieces', ps));
  return jsonb_build_object('return', rid, 'credit_note_no', cn, 'amount_paise', amt);
end $$;

revoke execute on function inventory.piece_for_sale(uuid, text), inventory.mark_sold(uuid, text[]), inventory.unsell(uuid, text[]),
  payments.gateway(), payments.start(uuid, text, uuid, bigint, text), payments.capture(uuid, text), payments.fail(uuid, text),
  payments.test_decide(uuid, boolean), pos.fy(timestamptz), pos.next_number(uuid, text), pos.gst_split(bigint, int), pos.ring_up(uuid, text),
  pos.create_sale(uuid, text[], text, text), pos.complete_sale(uuid), pos.payment_captured(uuid, uuid, bigint, bigint),
  pos.cancel_sale(uuid), pos.return_pieces(uuid, text[], text) from public;
grant execute on function payments.test_decide(uuid, boolean), pos.gst_split(bigint, int), pos.fy(timestamptz), pos.ring_up(uuid, text),
  pos.create_sale(uuid, text[], text, text), pos.cancel_sale(uuid), pos.return_pieces(uuid, text[], text) to authenticated;
grant execute on all functions in schema payments, pos, inventory to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('pos.sales', null, false, 'Store OS: POS — scan and bill consignment pieces, cash / UPI / card, GST invoice, returns');
