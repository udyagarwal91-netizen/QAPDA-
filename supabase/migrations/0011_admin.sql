-- 0011 Admin step 3: fee tiers, refill-margin rules, MRP approval (specs/admin; PRD 14.1, 17.1–17.2, 18.1;
-- decision 0007). Additive.

-- ---------------------------------------------------------------------------------------------------------
-- Fee tiers (PRD 18.1). The purchase limit is always exactly 2 × the fee (decision 0007). Rows are never deleted;
-- a tier is retired so existing franchisees keep it.
create schema if not exists franchise;

create table franchise.fee_tiers (
  id           uuid primary key default gen_random_uuid(),
  fee_paise    bigint not null unique check (fee_paise between 1000000 and 100000000),  -- ₹10,000 to ₹10,00,000
  limit_paise  bigint generated always as (fee_paise * 2) stored,
  created_by   uuid,
  created_at   timestamptz not null default now(),
  retired_at   timestamptz,
  retired_by   uuid
);
insert into franchise.fee_tiers (fee_paise) values (1000000), (2000000), (5000000), (10000000);

alter table franchise.fee_tiers enable row level security;
-- Tiers are public to logged-in users (a franchisee chooses one when joining).
create policy tiers_visible on franchise.fee_tiers for select to authenticated using (true);
grant usage on schema franchise to authenticated, service_role;
grant select on franchise.fee_tiers to authenticated;
grant all on franchise.fee_tiers to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Products get a category (rates and returnability are set per category, PRD 13.2, 17.2) and the competitor
-- references QAPDA uses in the brand audit (PRD 14.1).
alter table catalog.products add column category text;
alter table catalog.products add column competitor_refs jsonb not null default '[]'::jsonb;

-- Refill-margin rules (PRD 17.2). Never edited: each change is a new row from its start time; the latest row per
-- level and target is the one in force. bps null on a non-global row removes that override.
create table catalog.rate_rules (
  id          uuid primary key default gen_random_uuid(),
  seq         bigint generated always as identity,   -- order of entry: breaks ties between changes made in the same instant
  kind        text not null default 'refill_margin' check (kind in ('refill_margin')),
  scope       text not null check (scope in ('global', 'tier', 'category', 'brand', 'retailer')),
  scope_ref   text not null default '',          -- tier id, category name (lower case), brand or retailer org id
  bps         integer check (bps between 2000 and 10000),  -- 20% minimum; no maximum below 100% (decision 0007)
  starts_at   timestamptz not null default now(),
  set_by      uuid,
  set_at      timestamptz not null default now(),
  note        text,
  check ((scope = 'global') = (scope_ref = '')),
  check (scope <> 'global' or bps is not null)
);
create index rate_rules_lookup on catalog.rate_rules (kind, scope, scope_ref, starts_at desc);
create trigger rate_rules_no_change before update or delete on catalog.rate_rules
  for each row execute function ledger.refuse_change();
insert into catalog.rate_rules (scope, bps, note) values ('global', 4000, 'PRD default: 40% refill margin');

alter table catalog.rate_rules enable row level security;
-- Staff see all rules. Others see the global, tier and category rules and the ones naming their own organisation.
create policy rates_visible on catalog.rate_rules for select to authenticated
  using (identity.is_qapda_staff() or scope in ('global', 'tier', 'category')
         or scope_ref = any (select o::text from unnest(identity.my_org_ids()) o));
grant select on catalog.rate_rules to authenticated;
grant all on catalog.rate_rules to service_role;
grant usage on all sequences in schema catalog to service_role;

-- The rule in force for one level and target at a time (null when there is none or it was removed).
create or replace function catalog.rate_at(rule_scope text, ref text, at timestamptz)
returns catalog.rate_rules language sql stable security definer set search_path = '' as $$
  select r.* from catalog.rate_rules r
  where r.kind = 'refill_margin' and r.scope = rule_scope and r.scope_ref = coalesce(ref, '') and r.starts_at <= at
  order by r.starts_at desc, r.seq desc limit 1
$$;

-- Refill margin for a piece (PRD 17.2): the most specific setting wins —
-- retailer > fee tier > category > brand > global (category over brand: decision 0007).
-- Orders store the result when placed, so later changes apply only to new orders.
create or replace function catalog.refill_margin(retailer uuid, tier uuid, category text, brand uuid, at timestamptz default now())
returns table (bps integer, scope text) language plpgsql stable security definer set search_path = '' as $$
declare r catalog.rate_rules; lvl text;
begin
  foreach lvl in array array['retailer', 'tier', 'category', 'brand'] loop
    r := catalog.rate_at(lvl, case lvl when 'retailer' then retailer::text when 'tier' then tier::text
                                     when 'category' then lower(trim(category)) else brand::text end, at);
    if r.id is not null and r.bps is not null then bps := r.bps; scope := lvl; return next; return; end if;
  end loop;
  r := catalog.rate_at('global', '', at);
  bps := r.bps; scope := 'global'; return next;
end $$;

-- Admin sets or removes a margin. Staff only; logged with the old value (PRD 17.2).
create or replace function catalog.set_refill_margin(rule_scope text, ref text, new_bps integer, reason text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare old_rule catalog.rate_rules; new_id uuid; key text := case when rule_scope = 'category' then lower(trim(coalesce(ref, ''))) else coalesce(ref, '') end;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change margins'; end if;
  if rule_scope not in ('global', 'tier', 'category', 'brand', 'retailer') then raise exception 'Unknown level'; end if;
  if rule_scope = 'global' and new_bps is null then raise exception 'The global margin cannot be removed'; end if;
  if rule_scope <> 'global' and key = '' then raise exception 'Choose who this margin is for'; end if;
  if new_bps is not null and (new_bps < 2000 or new_bps > 10000) then raise exception 'Margin must be between 20%% and 100%%'; end if;
  if rule_scope = 'tier' and not exists (select 1 from franchise.fee_tiers t where t.id::text = key) then raise exception 'Unknown fee tier'; end if;
  if rule_scope in ('brand', 'retailer') and not exists (select 1 from identity.organisations o where o.id::text = key
       and o.kind = case rule_scope when 'brand' then 'brand' else 'franchisee' end) then
    raise exception 'Unknown %', rule_scope;
  end if;
  old_rule := catalog.rate_at(rule_scope, key, now());
  insert into catalog.rate_rules (scope, scope_ref, bps, set_by, note)
    values (rule_scope, key, new_bps, auth.uid(), reason) returning id into new_id;
  perform identity.audit(case when rule_scope in ('brand', 'retailer') then key::uuid end, 'refill_margin',
    'catalog.rate_rules:' || rule_scope || ':' || key, jsonb_build_object('bps', old_rule.bps), jsonb_build_object('bps', new_bps, 'note', reason));
  return new_id;
end $$;

-- Admin adds or retires a fee tier.
create or replace function franchise.add_fee_tier(fee bigint)
returns uuid language plpgsql security definer set search_path = '' as $$
declare new_id uuid;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change tiers'; end if;
  if fee < 1000000 or fee > 100000000 or fee % 100 <> 0 then raise exception 'Fee must be whole rupees from ₹10,000 to ₹10,00,000'; end if;
  if exists (select 1 from franchise.fee_tiers t where t.fee_paise = fee and t.retired_at is null) then raise exception 'That tier already exists'; end if;
  if exists (select 1 from franchise.fee_tiers t where t.fee_paise = fee) then
    update franchise.fee_tiers set retired_at = null, retired_by = null where fee_paise = fee returning id into new_id;
  else
    insert into franchise.fee_tiers (fee_paise, created_by) values (fee, auth.uid()) returning id into new_id;
  end if;
  perform identity.audit(null, 'tier_add', 'franchise.fee_tiers:' || new_id, null, jsonb_build_object('fee_paise', fee));
  return new_id;
end $$;

create or replace function franchise.retire_fee_tier(tier uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change tiers'; end if;
  update franchise.fee_tiers set retired_at = now(), retired_by = auth.uid() where id = tier and retired_at is null;
  if not found then raise exception 'Tier not found or already retired'; end if;
  perform identity.audit(null, 'tier_retire', 'franchise.fee_tiers:' || tier, null, null);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- MRP approval (PRD 14.1, 17.3; specs/catalog). The brand proposes an MRP; QAPDA approves it, sets a different one,
-- or rejects it. A brand that changes an MRP sends it back for approval. A product cannot go live, and franchisees
-- cannot see a SKU, until its MRP is approved.
alter table catalog.skus add column mrp_status text not null default 'pending' check (mrp_status in ('pending', 'approved', 'rejected'));
alter table catalog.skus add column mrp_proposed_paise bigint check (mrp_proposed_paise > 0);
alter table catalog.skus add column mrp_decided_by uuid;
alter table catalog.skus add column mrp_decided_at timestamptz;
alter table catalog.skus add column mrp_note text;

-- App writes (role 'authenticated') can never set the MRP status themselves.
create or replace function catalog.guard_mrp() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user = 'authenticated' then
    if tg_op = 'INSERT' or new.mrp_paise is distinct from old.mrp_paise then
      new.mrp_status := 'pending';
      new.mrp_proposed_paise := new.mrp_paise;
      new.mrp_decided_by := null; new.mrp_decided_at := null; new.mrp_note := null;
    else
      new.mrp_status := old.mrp_status; new.mrp_proposed_paise := old.mrp_proposed_paise;
      new.mrp_decided_by := old.mrp_decided_by; new.mrp_decided_at := old.mrp_decided_at; new.mrp_note := old.mrp_note;
    end if;
  end if;
  return new;
end $$;
create trigger skus_guard_mrp before insert or update on catalog.skus for each row execute function catalog.guard_mrp();

create or replace function catalog.guard_live() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.status = 'live' and new.ownership = 'brand' and exists (
       select 1 from catalog.skus s where s.product_id = new.id and s.mrp_status <> 'approved') then
    raise exception 'This product cannot go live: some MRPs are waiting for QAPDA approval';
  end if;
  return new;
end $$;
create trigger products_guard_live before insert or update of status on catalog.products
  for each row execute function catalog.guard_live();

-- A SKU added to a live product while its MRP is pending stays hidden from franchisees (browse rule below).
drop policy skus_browse on catalog.skus;
create policy skus_browse on catalog.skus for select to authenticated
  using (identity.is_approved_franchisee() and mrp_status = 'approved' and exists (select 1 from catalog.products p
         where p.id = catalog.skus.product_id and p.ownership = 'brand' and p.status = 'live'));

-- QAPDA approves (optionally at a different MRP) or rejects with a note. The 50% brand-rate cap still holds.
create or replace function catalog.decide_mrp(sku uuid, decision text, final_mrp bigint, decision_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare s catalog.skus;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can approve MRPs'; end if;
  if decision not in ('approved', 'rejected') then raise exception 'Decision must be approved or rejected'; end if;
  select * into s from catalog.skus where id = sku for update;
  if s.id is null then raise exception 'SKU not found'; end if;
  if decision = 'rejected' and coalesce(trim(decision_note), '') = '' then raise exception 'Give a reason for rejecting'; end if;
  if decision = 'approved' then
    if coalesce(final_mrp, s.mrp_paise) * 1 < s.brand_rate_paise * 2 then
      raise exception 'MRP % is too low for the brand rate of %: the brand rate must be at most half the MRP. Ask the brand to lower its rate.',
        to_char(coalesce(final_mrp, s.mrp_paise) / 100.0, 'FM99,99,99,990.00'), to_char(s.brand_rate_paise / 100.0, 'FM99,99,99,990.00');
    end if;
    update catalog.skus set mrp_paise = coalesce(final_mrp, s.mrp_paise), mrp_status = 'approved',
      mrp_decided_by = auth.uid(), mrp_decided_at = now(), mrp_note = decision_note where id = sku;
  else
    update catalog.skus set mrp_status = 'rejected', mrp_decided_by = auth.uid(), mrp_decided_at = now(), mrp_note = decision_note where id = sku;
  end if;
  perform identity.audit(s.org_id, 'mrp_' || decision, 'catalog.skus:' || sku,
    jsonb_build_object('mrp_paise', s.mrp_paise, 'status', s.mrp_status),
    jsonb_build_object('mrp_paise', coalesce(final_mrp, s.mrp_paise), 'status', decision, 'note', decision_note));
end $$;

-- ---------------------------------------------------------------------------------------------------------
revoke execute on all functions in schema catalog, franchise from public;
grant execute on function catalog.refill_margin(uuid, uuid, text, uuid, timestamptz), catalog.set_refill_margin(text, text, integer, text),
  catalog.decide_mrp(uuid, text, bigint, text), franchise.add_fee_tier(bigint), franchise.retire_fee_tier(uuid) to authenticated;
grant execute on all functions in schema catalog, franchise to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('admin.approvals',     null, false, 'Admin: KYC approvals queue'),
  ('admin.mrp_approvals', null, false, 'Admin: MRP approvals'),
  ('admin.rate_settings', null, false, 'Admin: refill-margin settings'),
  ('admin.tiers',         null, false, 'Admin: fee tiers');
