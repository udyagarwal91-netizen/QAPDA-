-- 0041 QAPDA campaigns seen by shops; own goods opted in or out (PRD 17.3: "Before a QAPDA campaign starts, every affected
-- retailer sees the discount and how much comes from his margin. Brand goods cannot be opted out; the retailer can opt his
-- own goods in or out of campaigns"). Decision 0031. Additive. Posts no money (own-goods prices change; settlement already
-- works on the price paid).

create table catalog.campaign_optins (
  rule_id    uuid not null references catalog.price_rules(id),
  org_id     uuid not null references identity.organisations(id),     -- the shop
  opted_by   uuid,
  opted_at   timestamptz not null default now(),
  primary key (rule_id, org_id)
);
alter table catalog.campaign_optins enable row level security;
create policy optins_visible on catalog.campaign_optins for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on catalog.campaign_optins to authenticated;
grant all on catalog.campaign_optins to service_role;

-- An own product's price today: the shop's price less the biggest live campaign it opted into ('all', or its category).
create or replace function catalog.own_price(item uuid) returns bigint
language sql stable security definer set search_path = '' as $$
  select i.price_paise - (i.price_paise * coalesce((select max(r.discount_bps) from catalog.price_rules r join catalog.campaign_optins c on c.rule_id = r.id and c.org_id = i.org_id
           where r.stopped_at is null and r.starts_at <= now() and (r.ends_at is null or r.ends_at > now())
             and (r.scope = 'all' or r.scope = 'category' and lower(r.scope_ref) = lower(coalesce(p.category, '')))), 0) + 5000) / 10000
    from catalog.own_items i join catalog.products p on p.id = i.product_id where i.id = item
$$;

-- The POS, the online catalogue and online orders use today's price (otherwise as 0018 / 0027).
create or replace function catalog.own_item_for_sale(shop uuid, scanned text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('ok', true, 'kind', 'own', 'id', i.id, 'code', i.code, 'label', concat_ws(' · ', p.name, i.colour, i.size),
                            'hsn', p.hsn, 'gst_bps', p.gst_bps, 'price_paise', catalog.own_price(i.id), 'list_price_paise', i.price_paise, 'stock', i.stock)
    from catalog.own_items i join catalog.products p on p.id = i.product_id
   where i.org_id = shop and i.code = scanned and i.active
$$;
create or replace function catalog.own_item_brief(item uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', i.id, 'org_id', i.org_id, 'label', concat_ws(' · ', p.name, i.colour, i.size), 'price_paise', catalog.own_price(i.id),
                            'list_price_paise', i.price_paise, 'hsn', p.hsn, 'gst_bps', p.gst_bps, 'stock', i.stock, 'online_status', i.online_status, 'active', i.active)
    from catalog.own_items i join catalog.products p on p.id = i.product_id where i.id = item
$$;
create or replace function b2c.nearby_own(lat double precision, lng double precision) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('own_item_id', i.id, 'shop', o.name, 'shop_id', o.id, 'name', p.name, 'colour', i.colour, 'size', i.size,
           'price_paise', catalog.own_price(i.id), 'mrp_paise', i.mrp_paise, 'in_stock', i.stock) order by p.name), '[]'::jsonb)
    from catalog.own_items i join catalog.products p on p.id = i.product_id join identity.organisations o on o.id = i.org_id
    join b2c.shop_profiles s on s.org_id = i.org_id
   where i.online_status = 'approved' and i.active and i.stock > 0 and s.online and o.status = 'approved'
     and b2c.distance_m(nearby_own.lat, nearby_own.lng, s.lat, s.lng) <= s.radius_m and config.switch_on('b2c.own_online')
$$;

-- The shop opts its own goods in or out of a campaign that has not ended.
create or replace function catalog.campaign_optin(shop uuid, rule uuid, opt_in boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare r catalog.price_rules;
begin
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Only the shop owner decides'; end if;
  select * into r from catalog.price_rules where id = rule;
  if r.id is null or r.stopped_at is not null or (r.ends_at is not null and r.ends_at <= now()) then raise exception 'This campaign has ended'; end if;
  if r.scope = 'brand' then raise exception 'This campaign is for one brand''s goods only'; end if;
  if opt_in then insert into catalog.campaign_optins (rule_id, org_id, opted_by) values (rule, shop, auth.uid()) on conflict do nothing;
  else delete from catalog.campaign_optins where rule_id = rule and org_id = shop; end if;
  perform identity.audit(shop, case when opt_in then 'campaign_opt_in' else 'campaign_opt_out' end, 'catalog.price_rules:' || rule, null, jsonb_build_object('name', r.name));
end $$;

-- What a shop sees: live and coming campaigns, the discount, that it comes out of his margin at the counter on brand goods
-- (PRD 17.3; online it comes from QAPDA's cut), and whether his own goods are in.
create or replace function catalog.my_campaigns(shop uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not identity.can_act(shop, array['franchisee_owner', 'cashier']) then raise exception 'Not allowed'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'scope', r.scope, 'scope_ref',
             case r.scope when 'brand' then (select name from identity.organisations where id::text = r.scope_ref) else r.scope_ref end,
             'discount_bps', r.discount_bps, 'starts_at', r.starts_at, 'ends_at', r.ends_at, 'live', r.starts_at <= now(),
             'own_goods_in', exists (select 1 from catalog.campaign_optins c where c.rule_id = r.id and c.org_id = shop),
             'own_goods_allowed', r.scope <> 'brand') order by r.starts_at)
      from catalog.price_rules r where r.stopped_at is null and (r.ends_at is null or r.ends_at > now())), '[]'::jsonb);
end $$;

revoke execute on function catalog.own_price(uuid) from public;
grant execute on function catalog.campaign_optin(uuid, uuid, boolean), catalog.my_campaigns(uuid) to authenticated;
grant execute on function b2c.nearby_own(double precision, double precision) to anon, authenticated;
grant execute on all functions in schema catalog, b2c to service_role;
