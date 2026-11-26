-- 0019 Shop stock and the stock audit (PRD 19.5, 16.7, 20.2). Additive. Posts no money.
-- Stock: every brand piece on the shop's shelf with its brand, product and days since receipt (day 25 warns, day 30
-- closes returns). Stock audit (default monthly): the shop scans every brand piece it has; when it finishes, each piece
-- still in its stock that was not scanned is "treated as sold" — no longer returnable or replaceable (PRD 20.2: no money).

-- The shop's brand pieces on its shelf.
create or replace function inventory.shop_stock(shop uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not config.switch_on('inventory.stock_view') then raise exception 'The stock screen is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can see its stock'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('serial', p.serial, 'status', p.status, 'received_at', p.received_at,
                                                      'brand', o.name, 'sku', catalog.sku_label(p.sku_id)) order by p.received_at, p.serial)
                     from inventory.pieces p join identity.organisations o on o.id = p.org_id
                    where p.holder_org_id = shop and p.status in ('received', 'closed')), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------------------------------------------
create table inventory.audits (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references identity.organisations(id),   -- the shop
  status       text not null default 'open' check (status in ('open', 'finished', 'abandoned')),
  started_by   uuid not null,
  started_at   timestamptz not null default now(),
  finished_by  uuid,
  finished_at  timestamptz,
  in_stock     integer,          -- brand pieces in stock when finished
  found        integer,
  missing      text[]            -- treated as sold
);
create unique index audits_one_open on inventory.audits (org_id) where status = 'open';
create table inventory.audit_scans (
  audit_id    uuid not null references inventory.audits(id),
  serial      text not null,
  scanned_at  timestamptz not null default now(),
  scanned_by  uuid,
  primary key (audit_id, serial)
);
alter table inventory.audits enable row level security;
alter table inventory.audit_scans enable row level security;
create policy audits_visible on inventory.audits for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy audit_scans_visible on inventory.audit_scans for select to authenticated
  using (exists (select 1 from inventory.audits a where a.id = audit_id and (identity.is_qapda_staff() or a.org_id = any (identity.my_org_ids()))));
grant select on inventory.audits, inventory.audit_scans to authenticated;
grant all on inventory.audits, inventory.audit_scans to service_role;

-- Start (or continue) the shop's audit.
create or replace function inventory.start_audit(shop uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare a uuid;
begin
  if not config.switch_on('inventory.stock_audit') then raise exception 'The stock audit is not open yet'; end if;
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Only the shop''s owner or cashier can count stock'; end if;
  select id into a from inventory.audits where org_id = shop and status = 'open';
  if a is not null then return a; end if;
  insert into inventory.audits (org_id, started_by) values (shop, auth.uid()) returning id into a;
  perform identity.audit(shop, 'stock_audit_started', 'inventory.audits:' || a, null, null);
  return a;
end $$;

-- Scan one piece into the audit. Returns {ok, reason?, found, in_stock}.
create or replace function inventory.audit_scan(audit uuid, piece text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a inventory.audits; s text := upper(regexp_replace(coalesce(piece, ''), '[\s-]', '', 'g')); p inventory.pieces; why text;
begin
  select * into a from inventory.audits where id = audit;
  if a.id is null or not identity.can_act(a.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Stock count not found'; end if;
  if a.status <> 'open' then raise exception 'This stock count is %', a.status; end if;
  select * into p from inventory.pieces where serial = s;
  if p.serial is null then why := 'This code is not a QAPDA piece';
  elsif p.holder_org_id is distinct from a.org_id then why := 'This piece belongs to another shop or brand — keep it aside; QAPDA has been told';
  elsif p.status not in ('received', 'closed') then why := 'This piece is ' || p.status || ' — it should not be on your shelf';
  elsif exists (select 1 from inventory.audit_scans where audit_id = audit and serial = s) then why := 'Already counted';
  end if;
  if why is not null then
    if p.serial is not null and why not in ('Already counted') then
      insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
        values (s, a.org_id, auth.uid(), 'audit', 'rejected', why, 'store-os', now());
      if p.holder_org_id is distinct from a.org_id then
        perform identity.audit(a.org_id, 'foreign_piece_at_audit', 'inventory.pieces:' || s, null, jsonb_build_object('holder', p.holder_org_id, 'brand', p.org_id));
      end if;
    end if;
    return jsonb_build_object('ok', false, 'reason', why,
      'found', (select count(*) from inventory.audit_scans where audit_id = audit));
  end if;
  insert into inventory.audit_scans (audit_id, serial, scanned_by) values (audit, s, auth.uid());
  return jsonb_build_object('ok', true, 'serial', s, 'sku', catalog.sku_label(p.sku_id),
    'found', (select count(*) from inventory.audit_scans where audit_id = audit),
    'in_stock', (select count(*) from inventory.pieces where holder_org_id = a.org_id and status in ('received', 'closed')));
end $$;

-- What finishing would do: pieces in stock not yet counted.
create or replace function inventory.audit_missing(audit uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare a inventory.audits;
begin
  select * into a from inventory.audits where id = audit;
  if a.id is null or not identity.can_act(a.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Stock count not found'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('serial', p.serial, 'sku', catalog.sku_label(p.sku_id)) order by p.serial)
                     from inventory.pieces p where p.holder_org_id = a.org_id and p.status in ('received', 'closed')
                      and not exists (select 1 from inventory.audit_scans x where x.audit_id = audit and x.serial = p.serial)), '[]'::jsonb);
end $$;

-- Finish (owner only): pieces not counted are treated as sold — no longer returnable; no money posts (PRD 20.2).
create or replace function inventory.finish_audit(audit uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare a inventory.audits; miss text[]; total int; n_found int;
begin
  select * into a from inventory.audits where id = audit for update;
  if a.id is null or not identity.can_act(a.org_id, array['franchisee_owner']) then raise exception 'Only the shop owner can finish a stock count'; end if;
  if a.status <> 'open' then raise exception 'This stock count is %', a.status; end if;
  perform 1 from inventory.pieces where holder_org_id = a.org_id and status in ('received', 'closed') order by serial for update;
  select count(*) into total from inventory.pieces where holder_org_id = a.org_id and status in ('received', 'closed');
  miss := array(select p.serial::text from inventory.pieces p where p.holder_org_id = a.org_id and p.status in ('received', 'closed')
                  and not exists (select 1 from inventory.audit_scans x where x.audit_id = audit and x.serial = p.serial) order by p.serial);
  n_found := total - coalesce(array_length(miss, 1), 0);
  if coalesce(array_length(miss, 1), 0) > 0 then
    insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
      select x, a.org_id, auth.uid(), 'audit', 'accepted', 'missing at stock count — treated as sold', 'store-os', now() from unnest(miss) x;
    update inventory.pieces set status = 'sold' where serial = any (miss);
  end if;
  update inventory.audits set status = 'finished', finished_by = auth.uid(), finished_at = now(), in_stock = total, found = n_found, missing = miss
    where id = audit;
  perform identity.audit(a.org_id, 'stock_audit_finished', 'inventory.audits:' || audit, null,
    jsonb_build_object('in_stock', total, 'found', n_found, 'missing', coalesce(array_length(miss, 1), 0)));
  return jsonb_build_object('in_stock', total, 'found', n_found, 'missing', to_jsonb(miss));
end $$;

-- Stop a count without changing anything (owner or cashier).
create or replace function inventory.abandon_audit(audit uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare a inventory.audits;
begin
  select * into a from inventory.audits where id = audit for update;
  if a.id is null or not identity.can_act(a.org_id, array['franchisee_owner', 'cashier']) then raise exception 'Stock count not found'; end if;
  if a.status <> 'open' then raise exception 'This stock count is %', a.status; end if;
  update inventory.audits set status = 'abandoned', finished_by = auth.uid(), finished_at = now() where id = audit;
end $$;

revoke execute on function inventory.shop_stock(uuid), inventory.start_audit(uuid), inventory.audit_scan(uuid, text), inventory.audit_missing(uuid),
  inventory.finish_audit(uuid), inventory.abandon_audit(uuid) from public;
grant execute on function inventory.shop_stock(uuid), inventory.start_audit(uuid), inventory.audit_scan(uuid, text), inventory.audit_missing(uuid),
  inventory.finish_audit(uuid), inventory.abandon_audit(uuid) to authenticated;
grant execute on all functions in schema inventory to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('inventory.stock_view', null, false, 'Store OS: brand stock on the shelf with days since receipt and day-25 warnings'),
  ('inventory.stock_audit', null, false, 'Store OS: monthly stock count — pieces not found are treated as sold');
