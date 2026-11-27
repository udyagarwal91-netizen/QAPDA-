-- 0033 POS works offline (PRD 19.3: "sales are queued on the device and synced when the network returns"). Decision 0026.
-- Additive. Posts no money: offline bills are cash only, and shop cash sales post no money (CLAUDE.md).
-- The device keeps a price pack of the shop's own stock; a bill made offline is sent later with its own reference, once.

alter table pos.sales add column client_ref text;
alter table pos.sales add column offline_at timestamptz;           -- when the bill was made on the device
alter table pos.sales add column offline_total_paise bigint;       -- what the customer paid offline
create unique index sales_client_ref on pos.sales (org_id, client_ref) where client_ref is not null;

-- Offline bills that could not be recorded (a piece sold online meanwhile, a price that changed, …): QAPDA and the shop sort them out.
create table pos.offline_problems (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references identity.organisations(id),
  client_ref   text not null,
  sold_at      timestamptz not null,
  codes        text[] not null,
  total_paise  bigint not null,
  reason       text not null,
  created_by   uuid,
  created_at   timestamptz not null default now(),
  resolved_at  timestamptz, resolved_by uuid, resolution text,
  unique (org_id, client_ref)
);
alter table pos.offline_problems enable row level security;
create policy offline_problems_visible on pos.offline_problems for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on pos.offline_problems to authenticated;
grant all on pos.offline_problems to service_role;

-- Inventory: the pieces the shop can sell right now.
create or replace function inventory.pieces_for_sale(shop uuid) returns table (serial text, sku_id uuid)
language sql stable security definer set search_path = '' as $$
  select serial, sku_id from inventory.pieces where holder_org_id = shop and status in ('received', 'closed')
$$;

-- The price pack the device keeps for offline billing: every sellable piece at QAPDA's price and every own product.
create or replace function pos.offline_pack(shop uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not config.switch_on('pos.offline') then raise exception 'Offline billing is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can sell'; end if;
  return jsonb_build_object('made_at', now(), 'shop', shop,
    'pieces', coalesce((select jsonb_agg(jsonb_build_object('serial', p.serial, 'label', i ->> 'label', 'code', i ->> 'code', 'hsn', i ->> 'hsn',
                         'gst_bps', (i ->> 'gst_bps')::int, 'price_paise', (i ->> 'price_paise')::bigint))
                         from inventory.pieces_for_sale(shop) p cross join lateral (select catalog.sku_sale_info(p.sku_id) i) x
                        where not exists (select 1 from pos.sale_lines l join pos.sales s on s.id = l.sale_id where l.piece_serial = p.serial and s.status = 'awaiting_payment')),
                       '[]'::jsonb),
    'own', case when config.switch_on('pos.own_products') then coalesce((
             select jsonb_agg(jsonb_build_object('code', i.code, 'label', concat_ws(' · ', pr.name, i.colour, i.size), 'hsn', pr.hsn, 'gst_bps', pr.gst_bps,
                              'price_paise', i.price_paise, 'stock', i.stock))
               from catalog.own_items i join catalog.products pr on pr.id = i.product_id where i.org_id = shop and i.active and i.stock > 0), '[]'::jsonb)
           else '[]'::jsonb end);
end $$;

-- Record a bill made offline, once (the device may send it again after a dropped connection).
-- If any piece can no longer be sold, or the total differs from what was charged, the bill goes to offline_problems instead.
create or replace function pos.sync_offline_sale(shop uuid, ref text, codes text[], sold_at timestamptz, paid_paise bigint, customer_phone text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare existing pos.sales; r jsonb; sale uuid; tot bigint;
begin
  if not config.switch_on('pos.offline') then raise exception 'Offline billing is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can sell'; end if;
  if ref !~ '^[A-Za-z0-9-]{8,64}$' then raise exception 'Bad bill reference'; end if;
  if sold_at > now() + interval '5 minutes' or sold_at < now() - interval '30 days' then raise exception 'Offline bills must be synced within 30 days'; end if;
  perform pg_advisory_xact_lock(hashtext(shop::text || ref));
  select * into existing from pos.sales where org_id = shop and client_ref = ref;
  if existing.id is not null then return jsonb_build_object('status', 'synced', 'sale', existing.id, 'invoice_no', existing.invoice_no, 'total_paise', existing.total_paise); end if;
  if exists (select 1 from pos.offline_problems where org_id = shop and client_ref = ref) then
    return jsonb_build_object('status', 'problem', 'reason', (select reason from pos.offline_problems where org_id = shop and client_ref = ref));
  end if;
  begin
    r := pos.create_sale(shop, codes, 'cash', customer_phone);
  exception when raise_exception then
    insert into pos.offline_problems (org_id, client_ref, sold_at, codes, total_paise, reason, created_by)
      values (shop, ref, sold_at, codes, paid_paise, sqlerrm, auth.uid());
    perform identity.audit(shop, 'offline_bill_problem', 'pos.offline_problems:' || ref, null, jsonb_build_object('reason', sqlerrm, 'paid_paise', paid_paise));
    return jsonb_build_object('status', 'problem', 'reason', sqlerrm);
  end;
  sale := (r ->> 'sale')::uuid; tot := (r ->> 'total_paise')::bigint;
  update pos.sales set client_ref = ref, offline_at = sold_at, offline_total_paise = paid_paise where id = sale;
  if tot <> paid_paise then
    -- Recorded (the stock is gone), but the price changed while offline: QAPDA looks at the difference.
    insert into pos.offline_problems (org_id, client_ref, sold_at, codes, total_paise, reason, created_by)
      values (shop, ref, sold_at, codes, paid_paise, 'Price changed while offline: charged ' || paid_paise || ' paise, today''s price ' || tot || ' paise', auth.uid());
  end if;
  return jsonb_build_object('status', 'synced', 'sale', sale, 'invoice_no', (select invoice_no from pos.sales where id = sale), 'total_paise', tot, 'differs', tot <> paid_paise);
end $$;

-- QAPDA closes a problem with a note (e.g. "piece sold online twice — shop to return cash to the online customer").
create or replace function pos.resolve_offline_problem(problem uuid, note text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can close these'; end if;
  if coalesce(length(trim(note)), 0) < 3 then raise exception 'Write what was decided'; end if;
  update pos.offline_problems set resolved_at = now(), resolved_by = auth.uid(), resolution = trim(note) where id = problem and resolved_at is null;
  if not found then raise exception 'Problem not found or already closed'; end if;
  perform identity.audit((select org_id from pos.offline_problems where id = problem), 'offline_bill_resolved', 'pos.offline_problems:' || problem, null, jsonb_build_object('note', trim(note)));
end $$;

revoke execute on function inventory.pieces_for_sale(uuid) from public;
grant execute on function pos.offline_pack(uuid), pos.sync_offline_sale(uuid, text, text[], timestamptz, bigint, text), pos.resolve_offline_problem(uuid, text) to authenticated;
grant execute on all functions in schema pos, inventory to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('pos.offline', null, false, 'Store OS: cash billing without internet, synced when the network returns');
