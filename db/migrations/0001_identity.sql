-- 0001 Identity: organisations (QAPDA, brands, franchisees), users and their roles.
create extension if not exists pgcrypto;
create schema if not exists identity;

create table identity.organisations (
  id          uuid primary key default gen_random_uuid(),
  kind        text not null check (kind in ('qapda', 'brand', 'franchisee')),
  name        text not null,
  gstin       text,
  pan         text,
  status      text not null default 'pending' check (status in ('pending', 'approved', 'suspended', 'exited')),
  parent_id   uuid references identity.organisations(id), -- sub-brand → brand
  created_at  timestamptz not null default now()
);

create table identity.memberships (
  user_id     uuid not null references auth.users(id) on delete cascade,
  org_id      uuid not null references identity.organisations(id) on delete cascade,
  role        text not null check (role in (
                'qapda_admin', 'qapda_ops',
                'brand_owner', 'catalog_manager', 'packing', 'accounts', 'returns_desk',
                'franchisee_owner', 'cashier', 'delivery_boy')),
  created_at  timestamptz not null default now(),
  primary key (user_id, org_id, role)
);

-- Organisations the logged-in user belongs to. Used by every row-level security rule.
create or replace function identity.my_org_ids() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct m.org_id), '{}')
  from identity.memberships m where m.user_id = auth.uid()
$$;

create or replace function identity.is_qapda_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from identity.memberships m
                 where m.user_id = auth.uid() and m.role in ('qapda_admin', 'qapda_ops'))
$$;

create or replace function identity.is_approved_franchisee() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from identity.memberships m join identity.organisations o on o.id = m.org_id
                 where m.user_id = auth.uid() and o.kind = 'franchisee' and o.status = 'approved')
$$;

grant usage on schema identity to authenticated, service_role;
grant execute on function identity.my_org_ids(), identity.is_qapda_staff(), identity.is_approved_franchisee() to authenticated;
