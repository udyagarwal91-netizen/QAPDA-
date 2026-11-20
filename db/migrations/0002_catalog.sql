-- 0002 Catalog: product (master SKU) → SKU (colour × size) → selling unit (box). PRD Section 15.
create schema if not exists catalog;

create table catalog.products (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references identity.organisations(id),  -- the brand, or a franchisee for own goods
  ownership   text not null check (ownership in ('brand', 'own')),
  base_code   text not null,
  name        text not null,
  collection  text,
  tags        text[] not null default '{}',
  hsn         text not null,
  gst_bps     integer not null check (gst_bps between 0 and 2800),
  returnable  boolean not null default true,
  try_and_buy boolean not null default false,
  status      text not null default 'draft' check (status in ('draft', 'live', 'archived')),
  created_at  timestamptz not null default now(),
  unique (org_id, base_code)
);

create table catalog.skus (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null references identity.organisations(id),
  product_id        uuid not null references catalog.products(id),
  code              text not null,
  colour            text,
  size              text not null,
  mrp_paise         bigint not null check (mrp_paise > 0),
  brand_rate_paise  bigint not null check (brand_rate_paise > 0),
  created_at        timestamptz not null default now(),
  unique (org_id, code),
  -- PRD 17.1: brand rate can never exceed 50% of MRP.
  constraint brand_rate_cap check (brand_rate_paise * 2 <= mrp_paise)
);

create table catalog.selling_units (
  id              uuid primary key default gen_random_uuid(),
  org_id          uuid not null references identity.organisations(id),
  product_id      uuid not null references catalog.products(id),
  code            text not null,
  name            text,
  colour_rule     text not null check (colour_rule in ('buyer_picks_one', 'brand_locks_set', 'buyer_picks_several', 'none')),
  size_rule       text not null check (size_rule in ('brand_locks_ratio', 'buyer_splits_total', 'any_size_moq')),
  rule_detail     jsonb not null default '{}', -- locked colours, size ratio, min colours, per-colour total or MOQ
  pieces_per_box  integer check (pieces_per_box > 0),
  discount_bps    integer not null default 0 check (discount_bps between 0 and 10000),
  unique (org_id, code)
);

grant usage on schema catalog to authenticated, service_role;
