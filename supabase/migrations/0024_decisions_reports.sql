-- 0024 Admin decides receiving / return problems; stock reports for Admin and brands (PRD 19.5, 20.5, 14.3; decision 0019).
-- Additive. Posts no money directly: a decision moves the pieces to whoever is responsible, and the day-30 close then pays
-- the brand only for pieces a shop holds (a written-off piece is never paid).

-- ---------------------------------------------------------------------------------------------------------
-- Inventory: piece moves a decision can make.
-- Pieces the shop is found to have: received by the shop now (its 30-day clock starts now).
create or replace function inventory.decide_to_shop(shop uuid, serials text[]) returns void
language sql security definer set search_path = '' as $$
  update inventory.pieces set status = 'received', holder_org_id = shop, received_at = now()
   where serial = any (serials) and status in ('dispatched', 'returned');
  insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    select x, shop, auth.uid(), 'audit', 'accepted', 'QAPDA decision: with the shop', 'admin', now() from unnest(serials) x;
$$;
-- Pieces lost or the brand's fault: written off (never sold, never paid).
create or replace function inventory.decide_write_off(serials text[]) returns void
language sql security definer set search_path = '' as $$
  update inventory.pieces set status = 'void', holder_org_id = null where serial = any (serials) and status in ('dispatched', 'returned');
  insert into inventory.scan_events (piece_serial, org_id, user_id, action, result, reason, device_id, scanned_at)
    select p.serial, p.org_id, auth.uid(), 'audit', 'accepted', 'QAPDA decision: written off', 'admin', now() from inventory.pieces p where p.serial = any (serials);
$$;
-- Pieces the brand actually has back: into its stock.
create or replace function inventory.decide_to_brand(serials text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare c record;
begin
  for c in select sku_id, count(*)::int n from inventory.pieces where serial = any (serials) and status in ('dispatched', 'returned') group by sku_id loop
    perform catalog.return_stock(c.sku_id, c.n);
  end loop;
  update inventory.pieces set status = 'printed', holder_org_id = null, box_serial = null, received_at = null where serial = any (serials) and status in ('dispatched', 'returned');
end $$;

-- ---------------------------------------------------------------------------------------------------------
alter table orders.discrepancies add column outcome text check (outcome in ('to_shop', 'to_brand', 'write_off', 'no_change'));

-- QAPDA decides a problem (PRD 20.5: within 7 days, from the scan log). Pieces go where the decision says.
create or replace function orders.decide_discrepancy(d uuid, decision text, reason_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare x orders.discrepancies;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can decide'; end if;
  if coalesce(trim(reason_text), '') = '' then raise exception 'Write the reason (both sides see it)'; end if;
  select * into x from orders.discrepancies where id = d for update;
  if x.id is null then raise exception 'Not found'; end if;
  if x.status <> 'open' then raise exception 'Already decided'; end if;
  if decision not in ('to_shop', 'to_brand', 'write_off', 'no_change') then raise exception 'Choose a decision'; end if;
  if decision <> 'no_change' and coalesce(array_length(x.pieces, 1), 0) = 0 then raise exception 'This problem has no pieces listed — choose "No change"'; end if;
  if decision = 'to_shop' then perform inventory.decide_to_shop(x.franchisee_id, x.pieces);
  elsif decision = 'to_brand' then perform inventory.decide_to_brand(x.pieces);
  elsif decision = 'write_off' then perform inventory.decide_write_off(x.pieces);
  end if;
  update orders.discrepancies set status = 'resolved', outcome = decision, resolution = trim(reason_text), resolved_by = auth.uid(), resolved_at = now() where id = d;
  perform identity.audit(x.org_id, 'discrepancy_decided', 'orders.discrepancies:' || d, jsonb_build_object('status', 'open'),
    jsonb_build_object('outcome', decision, 'note', trim(reason_text), 'pieces', x.pieces));
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Reports.
-- Brand: its stock at each shop — pieces, MRP and brand-rate value, age, sold, past day 30 (PRD 19.5, 14.3).
create or replace function inventory.consignment(brand uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or identity.can_act(brand, array['brand_owner', 'accounts'])) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(r order by (r ->> 'pieces')::int desc) from (
    select jsonb_build_object('shop', o.name, 'shop_id', o.id,
      'pieces', count(*) filter (where p.status in ('received', 'closed')),
      'mrp_paise', coalesce(sum(k.mrp_paise) filter (where p.status in ('received', 'closed')), 0),
      'brand_paise', coalesce(sum(k.brand_rate_paise) filter (where p.status in ('received', 'closed')), 0),
      'returnable', count(*) filter (where p.status = 'received' and p.received_at > now() - interval '30 days'),
      'closing', count(*) filter (where p.status = 'received' and p.received_at <= now() - interval '25 days' and p.received_at > now() - interval '30 days'),
      'past30', count(*) filter (where p.closed_at is not null),
      'sold', count(*) filter (where p.status = 'sold'),
      'on_the_way', count(*) filter (where p.status = 'dispatched')) r
    from inventory.pieces p join catalog.skus k on k.id = p.sku_id
    left join inventory.boxes b on b.serial = p.box_serial
    join identity.organisations o on o.id = coalesce(p.holder_org_id, b.addressed_to)
    where p.org_id = brand and o.kind = 'franchisee' and p.status in ('dispatched', 'received', 'closed', 'sold')
    group by o.id, o.name) t), '[]'::jsonb);
end $$;

-- QAPDA: stock age across shops (PRD Admin "Stock age").
create or replace function inventory.stock_age() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff'; end if;
  return coalesce((select jsonb_agg(r order by (r ->> 'mrp_paise')::bigint desc) from (
    select jsonb_build_object('shop', o.name, 'brand', br.name,
      'd0_10', count(*) filter (where p.received_at > now() - interval '10 days'),
      'd10_25', count(*) filter (where p.received_at <= now() - interval '10 days' and p.received_at > now() - interval '25 days'),
      'd25_30', count(*) filter (where p.received_at <= now() - interval '25 days' and p.received_at > now() - interval '30 days'),
      'd30_plus', count(*) filter (where p.received_at <= now() - interval '30 days'),
      'mrp_paise', coalesce(sum(k.mrp_paise), 0)) r
    from inventory.pieces p join catalog.skus k on k.id = p.sku_id join identity.organisations o on o.id = p.holder_org_id
    join identity.organisations br on br.id = p.org_id
    where p.status in ('received', 'closed') group by o.name, br.name) t), '[]'::jsonb);
end $$;

-- QAPDA: the audit log, newest first, optionally for one action (PRD 23: every change logged).
create or replace function identity.audit_log(only_action text default null, max_rows int default 200) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('at', e.at, 'action', e.action, 'target', e.target, 'org', o.name,
           'by', (select u.phone from auth.users u where u.id = e.user_id), 'before', e.before, 'after', e.after) order by e.at desc)
    from (select * from audit.events where only_action is null or action = only_action order by at desc limit least(max_rows, 1000)) e
    left join identity.organisations o on o.id = e.org_id), '[]'::jsonb);
end $$;

revoke execute on function inventory.decide_to_shop(uuid, text[]), inventory.decide_write_off(text[]), inventory.decide_to_brand(text[]),
  orders.decide_discrepancy(uuid, text, text), inventory.consignment(uuid), inventory.stock_age(), identity.audit_log(text, int) from public;
grant execute on function orders.decide_discrepancy(uuid, text, text), inventory.consignment(uuid), inventory.stock_age(), identity.audit_log(text, int) to authenticated;
grant execute on all functions in schema inventory, orders to service_role;
grant execute on function identity.audit_log(text, int) to service_role;
