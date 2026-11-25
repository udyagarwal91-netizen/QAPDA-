-- 0012 Catalog listing (step 4): categories, product set-up fields, images, stock, box rules, save and publish.
-- PRD 13.2, 15.1–15.6, 17; specs/catalog; decision 0008 (no pack discount, CSV bulk). Additive.

-- ---------------------------------------------------------------------------------------------------------
-- Categories with their customer-return rules (PRD 13.2). QAPDA maintains the list.
create table catalog.categories (
  name                 text primary key,
  returnable           boolean not null,
  try_and_buy_allowed  boolean not null,
  note                 text,
  sort                 integer not null default 0
);
insert into catalog.categories (name, returnable, try_and_buy_allowed, note, sort) values
  ('Innerwear',        false, false, 'Briefs, trunks, vests, boxers, bras, panties. Non-returnable (hygiene).', 1),
  ('Topwear',          true,  true,  'T-shirts, polos, shirts, sweatshirts. Tags intact, unused.', 2),
  ('Bottomwear',       true,  true,  'Track pants, jeans, joggers, shorts. Tags intact, unused.', 3),
  ('Thermals',         true,  true,  'Tags intact, unused.', 4),
  ('Sleepwear',        true,  true,  'Tags intact, unused.', 5),
  ('Accessories',      false, false, 'Socks, towels, caps. Non-returnable by default (hygiene).', 6),
  ('Infants clothing', false, false, 'Case by case: accepted only for manufacturing defects, at QAPDA''s discretion.', 7);
alter table catalog.categories enable row level security;
create policy categories_visible on catalog.categories for select to authenticated using (true);
grant select on catalog.categories to authenticated;
grant all on catalog.categories to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Product set-up fields from the listing screen (PRD 15.2 step 1).
alter table catalog.products add column sub_brand    text;
alter table catalog.products add column description  text;
alter table catalog.products add column has_colours  boolean not null default true;
alter table catalog.products add column sizes        text[] not null default '{}';
alter table catalog.products add column colours      jsonb not null default '[]'::jsonb;  -- [{name, hex, code}]
alter table catalog.products add column code_style   text not null default 'initials' check (code_style in ('initials', 'short', 'custom'));
alter table catalog.products add column brand_prefix boolean not null default false;
alter table catalog.products add column updated_at   timestamptz not null default now();

-- Stock at the brand, entered once per child SKU (PRD 15.1).
alter table catalog.skus add column stock integer not null default 0 check (stock >= 0);

-- Selling units: pack image and status. Pieces per box is calculated from the rules (PRD 15.3).
-- discount_bps stays 0: no pack discount for now (decision 0008).
alter table catalog.selling_units add column pack_image text;
alter table catalog.selling_units add column position integer not null default 0;
alter table catalog.selling_units add constraint no_pack_discount check (discount_bps = 0);

-- Product images, each tagged to a colour or 'All'; position 0 is the primary (PRD 15.2 step 2).
create table catalog.images (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references identity.organisations(id),
  product_id  uuid not null references catalog.products(id) on delete cascade,
  path        text not null,              -- in the public 'product-images' bucket, under '<org id>/'
  colour_tag  text not null default 'All',
  position    integer not null default 0,
  created_at  timestamptz not null default now()
);
create index images_product_idx on catalog.images (product_id, position);
alter table catalog.images enable row level security;
create policy images_owner on catalog.images for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy images_browse on catalog.images for select to authenticated
  using (identity.is_approved_franchisee() and exists (select 1 from catalog.products p
         where p.id = catalog.images.product_id and p.ownership = 'brand' and p.status = 'live'));
grant select on catalog.images to authenticated;
grant all on catalog.images to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Boxes a selling unit can fill from current stock (PRD 15.3). Mirrors core/catalog packs.ts:
--   per colour: ratio → min over sizes of floor(stock / ratio); split → floor(colour stock / pieces per colour)
--   buyer picks one → sum over colours; brand locks set → min over the set; buyer picks several (min N) →
--   floor(sum over colours / N); no colour → the single colourless line; any size (MOQ) → floor(all stock / MOQ).
create or replace function catalog.unit_boxes_available(unit_id uuid) returns integer
language plpgsql stable security definer set search_path = '' as $$
declare
  u catalog.selling_units; p catalog.products;
  scope text[]; c text; per int; total bigint := 0; best int := null; n int; colourless boolean := false;
  ratio jsonb; s text; r int; q int; m int;
begin
  select * into u from catalog.selling_units where id = unit_id;
  select * into p from catalog.products where id = u.product_id;
  if u.id is null then return 0; end if;
  if not p.has_colours or u.colour_rule = 'none' then colourless := true; scope := array[''];
  elsif u.colour_rule = 'brand_locks_set' then
    scope := coalesce(array(select jsonb_array_elements_text(u.rule_detail -> 'locked_colours')), '{}');
  else scope := coalesce(array(select x ->> 'name' from jsonb_array_elements(p.colours) x), '{}');
  end if;
  if coalesce(array_length(scope, 1), 0) = 0 then return 0; end if;

  if u.size_rule = 'any_size_moq' then
    select coalesce(sum(k.stock), 0) into total from catalog.skus k
      where k.product_id = p.id and (colourless or k.colour = any (scope));
    m := greatest(coalesce((u.rule_detail ->> 'moq')::int, 0), 1);
    return (total / m)::int;
  end if;

  ratio := coalesce(u.rule_detail -> 'ratio', '{}'::jsonb);
  foreach c in array scope loop
    if u.size_rule = 'brand_locks_ratio' then
      per := null;
      for s, r in select key, value::int from jsonb_each_text(ratio) where value::int > 0 loop
        select coalesce(sum(k.stock), 0) into q from catalog.skus k
          where k.product_id = p.id and k.size = s and (colourless or k.colour = c);
        per := least(coalesce(per, q / r), q / r);
      end loop;
      per := coalesce(per, 0);
    else -- buyer_splits_total
      select coalesce(sum(k.stock), 0) into q from catalog.skus k where k.product_id = p.id and (colourless or k.colour = c);
      per := q / greatest(coalesce((u.rule_detail ->> 'per_colour')::int, 0), 1);
    end if;
    total := total + per;
    best := least(coalesce(best, per), per);
  end loop;

  if u.colour_rule = 'brand_locks_set' then return coalesce(best, 0); end if;
  if u.colour_rule = 'buyer_picks_several' then
    n := greatest(coalesce((u.rule_detail ->> 'min_colours')::int, 2), 1);
    return (total / n)::int;
  end if;
  return total::int;  -- buyer picks one, or no colour
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Save a product with its SKUs and selling units in one step (listing screen and bulk upload). Brand Owner or
-- Catalog Manager of an approved brand (or the franchisee owner for his own goods). mode 'replace' makes the SKU
-- and unit lists exactly what was sent (editor); 'merge' only adds or updates (bulk upload).
-- A new or changed MRP goes back to QAPDA for approval. Returns the product id.
create or replace function catalog.save_product(prod jsonb, mode text default 'replace')
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  org uuid := (prod ->> 'org_id')::uuid;
  pid uuid := nullif(prod ->> 'id', '')::uuid;
  existing catalog.products;
  cat catalog.categories;
  sku jsonb; unit jsonb; old_sku catalog.skus;
  codes text[] := '{}'; unit_ids uuid[] := '{}'; uid uuid;
  mrp bigint; rate bigint; dup text;
begin
  if mode not in ('replace', 'merge') then raise exception 'Unknown save mode'; end if;
  if not identity.can_act(org, array['brand_owner', 'catalog_manager', 'franchisee_owner']) then
    raise exception 'You cannot list products for this organisation';
  end if;
  if coalesce(trim(prod ->> 'name'), '') = '' then raise exception 'Product name is required'; end if;
  if coalesce(trim(prod ->> 'base_code'), '') = '' then raise exception 'Base code is required'; end if;
  select * into cat from catalog.categories where name = prod ->> 'category';
  if prod ->> 'category' is not null and cat.name is null then raise exception 'Unknown category %', prod ->> 'category'; end if;

  if pid is not null then
    select * into existing from catalog.products where id = pid for update;
    if existing.id is null or existing.org_id <> org then raise exception 'Product not found'; end if;
  end if;

  if pid is null then
    insert into catalog.products (org_id, ownership, base_code, name, hsn, gst_bps, status)
      values (org, case (select kind from identity.organisations where id = org) when 'brand' then 'brand' else 'own' end,
              upper(trim(prod ->> 'base_code')), trim(prod ->> 'name'), coalesce(prod ->> 'hsn', ''), coalesce((prod ->> 'gst_bps')::int, 0), 'draft')
      returning id into pid;
  end if;
  update catalog.products set
    base_code = upper(trim(prod ->> 'base_code')), name = trim(prod ->> 'name'),
    hsn = coalesce(nullif(trim(prod ->> 'hsn'), ''), ''), gst_bps = coalesce((prod ->> 'gst_bps')::int, 0),
    collection = nullif(trim(prod ->> 'collection'), ''), sub_brand = nullif(trim(prod ->> 'sub_brand'), ''),
    tags = coalesce(array(select jsonb_array_elements_text(prod -> 'tags')), '{}'),
    category = cat.name, description = nullif(trim(prod ->> 'description'), ''),
    -- PRD 13.2 / 15.6: non-returnable categories are non-returnable with Try and Buy off.
    returnable = coalesce(cat.returnable, true),
    try_and_buy = coalesce(cat.try_and_buy_allowed, false) and coalesce((prod ->> 'try_and_buy')::boolean, false),
    has_colours = coalesce((prod ->> 'has_colours')::boolean, true),
    sizes = coalesce(array(select jsonb_array_elements_text(prod -> 'sizes')), '{}'),
    colours = coalesce(prod -> 'colours', '[]'::jsonb),
    code_style = coalesce(prod ->> 'code_style', 'initials'), brand_prefix = coalesce((prod ->> 'brand_prefix')::boolean, false),
    competitor_refs = coalesce(prod -> 'competitor_refs', '[]'::jsonb), updated_at = now()
  where id = pid;

  -- SKUs: codes unique within the product upload (the table keeps them unique across the brand).
  select c into dup from (select upper(trim(x ->> 'code')) c from jsonb_array_elements(coalesce(prod -> 'skus', '[]')) x) t
    group by c having count(*) > 1 limit 1;
  if dup is not null then raise exception 'SKU code % is used twice', dup; end if;
  for sku in select * from jsonb_array_elements(coalesce(prod -> 'skus', '[]')) loop
    mrp := (sku ->> 'mrp_paise')::bigint; rate := (sku ->> 'brand_rate_paise')::bigint;
    if mrp is null or mrp <= 0 then raise exception 'SKU %: MRP is required', sku ->> 'code'; end if;
    if rate is null or rate <= 0 then raise exception 'SKU %: brand rate is required', sku ->> 'code'; end if;
    if rate * 2 > mrp then raise exception 'SKU %: brand rate cannot be more than 50%% of MRP', sku ->> 'code'; end if;
    if coalesce((sku ->> 'stock')::int, 0) < 0 then raise exception 'SKU %: stock cannot be negative', sku ->> 'code'; end if;
    codes := codes || upper(trim(sku ->> 'code'));
    select * into old_sku from catalog.skus where org_id = org and code = upper(trim(sku ->> 'code'));
    if old_sku.id is not null and old_sku.product_id <> pid then
      raise exception 'SKU code % is already used by another product of this brand', upper(trim(sku ->> 'code'));
    end if;
    if old_sku.id is null then
      insert into catalog.skus (org_id, product_id, code, colour, size, mrp_paise, brand_rate_paise, stock, mrp_status, mrp_proposed_paise)
        values (org, pid, upper(trim(sku ->> 'code')), nullif(sku ->> 'colour', ''), sku ->> 'size', mrp, rate,
                coalesce((sku ->> 'stock')::int, 0), 'pending', mrp);
    else
      update catalog.skus set colour = nullif(sku ->> 'colour', ''), size = sku ->> 'size', brand_rate_paise = rate,
        stock = coalesce((sku ->> 'stock')::int, 0),
        -- A changed MRP goes back to QAPDA; an unchanged one keeps its approval (PRD 17.3).
        mrp_status = case when mrp <> old_sku.mrp_paise then 'pending' else old_sku.mrp_status end,
        mrp_proposed_paise = case when mrp <> old_sku.mrp_paise then mrp else old_sku.mrp_proposed_paise end,
        mrp_paise = mrp,
        mrp_decided_by = case when mrp <> old_sku.mrp_paise then null else old_sku.mrp_decided_by end,
        mrp_decided_at = case when mrp <> old_sku.mrp_paise then null else old_sku.mrp_decided_at end
      where id = old_sku.id;
    end if;
  end loop;
  if mode = 'replace' then
    -- A SKU with printed QR pieces can never be removed (the pieces point to it; the database refuses).
    begin
      delete from catalog.skus k where k.product_id = pid and not (k.code = any (codes));
    exception when foreign_key_violation then
      raise exception 'A SKU with printed QR stickers cannot be removed';
    end;
  end if;

  -- Selling units (PRD 15.3). Pieces per box are calculated here, never typed.
  for unit in select * from jsonb_array_elements(coalesce(prod -> 'units', '[]')) loop
    uid := nullif(unit ->> 'id', '')::uuid;
    if coalesce((unit ->> 'pieces_per_box')::int, 0) <= 0 then raise exception 'Selling unit %: it holds no pieces', unit ->> 'code'; end if;
    if uid is null or not exists (select 1 from catalog.selling_units where id = uid and product_id = pid) then
      insert into catalog.selling_units (org_id, product_id, code, name, colour_rule, size_rule, rule_detail, pieces_per_box, pack_image, position)
        values (org, pid, upper(trim(unit ->> 'code')), nullif(trim(unit ->> 'name'), ''), unit ->> 'colour_rule', unit ->> 'size_rule',
                coalesce(unit -> 'rule_detail', '{}'), (unit ->> 'pieces_per_box')::int, nullif(unit ->> 'pack_image', ''),
                coalesce((unit ->> 'position')::int, 0))
        returning id into uid;
    else
      update catalog.selling_units set code = upper(trim(unit ->> 'code')), name = nullif(trim(unit ->> 'name'), ''),
        colour_rule = unit ->> 'colour_rule', size_rule = unit ->> 'size_rule', rule_detail = coalesce(unit -> 'rule_detail', '{}'),
        pieces_per_box = (unit ->> 'pieces_per_box')::int, pack_image = nullif(unit ->> 'pack_image', ''),
        position = coalesce((unit ->> 'position')::int, 0)
      where id = uid;
    end if;
    unit_ids := unit_ids || uid;
  end loop;
  if mode = 'replace' then
    delete from catalog.selling_units where product_id = pid and not (id = any (unit_ids));
  end if;

  -- Images: the list sent is the full list, in order (editor only).
  if prod ? 'images' then
    delete from catalog.images where product_id = pid;
    insert into catalog.images (org_id, product_id, path, colour_tag, position)
      select org, pid, x ->> 'path', coalesce(x ->> 'colour_tag', 'All'), (ord - 1)::int
      from jsonb_array_elements(prod -> 'images') with ordinality as t(x, ord)
      where x ->> 'path' like org::text || '/%';
  end if;

  -- A live product whose MRP went back to pending, or that no longer passes, returns to draft.
  if (select status from catalog.products where id = pid) = 'live' and exists (
       select 1 from catalog.skus k where k.product_id = pid and k.mrp_status <> 'approved') then
    update catalog.products set status = 'draft' where id = pid;
  end if;
  perform identity.audit(org, 'product_save', 'catalog.products:' || pid, null,
                         jsonb_build_object('name', prod ->> 'name', 'skus', jsonb_array_length(coalesce(prod -> 'skus', '[]')), 'mode', mode));
  return pid;
end $$;

-- What stops a product from going live (PRD 15.6). Empty list = ready.
create or replace function catalog.publish_blockers(pid uuid) returns text[]
language plpgsql stable security definer set search_path = '' as $$
declare p catalog.products; out text[] := '{}'; u record;
begin
  select * into p from catalog.products where id = pid;
  if p.id is null or not (p.org_id = any (identity.my_org_ids()) or identity.is_qapda_staff()) then return array['Product not found']; end if;
  if (select status from identity.organisations where id = p.org_id) <> 'approved' then out := out || 'Your brand is waiting for QAPDA approval'::text; end if;
  if coalesce(p.hsn, '') = '' then out := out || 'HSN code is missing'::text; end if;
  if p.gst_bps is null or p.gst_bps <= 0 then out := out || 'GST % is missing'::text; end if;
  if p.category is null then out := out || 'Choose a category'::text; end if;
  if not exists (select 1 from catalog.images i where i.product_id = pid) then out := out || 'Add at least one image'::text; end if;
  if not exists (select 1 from catalog.skus k where k.product_id = pid) then out := out || 'Add SKUs'::text; end if;
  if exists (select 1 from catalog.skus k where k.product_id = pid and k.mrp_status = 'pending') then out := out || 'Some MRPs are waiting for QAPDA approval'::text; end if;
  if exists (select 1 from catalog.skus k where k.product_id = pid and k.mrp_status = 'rejected') then out := out || 'QAPDA rejected some MRPs — see the SKUs tab'::text; end if;
  if not exists (select 1 from catalog.selling_units s where s.product_id = pid) then out := out || 'Add a selling unit'::text; end if;
  for u in select s.id, s.code from catalog.selling_units s where s.product_id = pid loop
    if catalog.unit_boxes_available(u.id) < 1 then out := out || ('Selling unit ' || u.code || ': stock cannot fill one box')::text; end if;
  end loop;
  return out;
end $$;

create or replace function catalog.set_product_live(pid uuid, live boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare p catalog.products; blockers text[];
begin
  select * into p from catalog.products where id = pid for update;
  if p.id is null or not identity.can_act(p.org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']) then
    raise exception 'You cannot publish this product';
  end if;
  if live then
    blockers := catalog.publish_blockers(pid);
    if array_length(blockers, 1) > 0 then raise exception 'Not ready to go live: %', array_to_string(blockers, '; '); end if;
    update catalog.products set status = 'live', updated_at = now() where id = pid;
  else
    update catalog.products set status = 'draft', updated_at = now() where id = pid;
  end if;
  perform identity.audit(p.org_id, case when live then 'product_live' else 'product_unlist' end, 'catalog.products:' || pid, null, null);
end $$;

revoke execute on function catalog.unit_boxes_available(uuid), catalog.save_product(jsonb, text),
  catalog.publish_blockers(uuid), catalog.set_product_live(uuid, boolean) from public;
grant execute on function catalog.unit_boxes_available(uuid), catalog.save_product(jsonb, text),
  catalog.publish_blockers(uuid), catalog.set_product_live(uuid, boolean) to authenticated, service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Product images bucket: public to read (catalogue photos), only the brand's listing roles write into its folder.
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      values ('product-images', 'product-images', true, 10485760, array['image/jpeg', 'image/png', 'image/webp'])
      on conflict (id) do nothing;
    execute $p$ create policy product_images_write on storage.objects for insert to authenticated
      with check (bucket_id = 'product-images' and identity.can_act(((storage.foldername(name))[1])::uuid,
                  array['brand_owner', 'catalog_manager', 'franchisee_owner'])) $p$;
    execute $p$ create policy product_images_delete on storage.objects for delete to authenticated
      using (bucket_id = 'product-images' and identity.can_act(((storage.foldername(name))[1])::uuid,
             array['brand_owner', 'catalog_manager', 'franchisee_owner'])) $p$;
  end if;
end $$;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('catalog.listing',     null, false, 'Brand Panel: products list and the five-tab product editor'),
  ('catalog.bulk_upload', null, false, 'Brand Panel: CSV bulk upload');
