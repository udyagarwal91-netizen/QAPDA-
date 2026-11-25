-- 0006 Row-level security: each organisation sees only its own rows. Architecture Section 5.
-- Apps never write money or scans directly: those go through server code with the service role.

alter table identity.organisations enable row level security;
alter table identity.memberships   enable row level security;
alter table catalog.products       enable row level security;
alter table catalog.skus           enable row level security;
alter table catalog.selling_units  enable row level security;
alter table inventory.boxes        enable row level security;
alter table inventory.pieces       enable row level security;
alter table inventory.scan_events  enable row level security;
alter table ledger.accounts        enable row level security;
alter table ledger.journal_entries enable row level security;
alter table ledger.journal_lines   enable row level security;
alter table audit.events           enable row level security;

-- Identity
create policy own_orgs on identity.organisations for select to authenticated
  using (id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy own_memberships on identity.memberships for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());

-- Catalog: the owner reads and edits its products. Approved franchisees may browse live brand products (B2B cart);
-- other brands never see a competitor's products or rates.
create policy catalog_owner on catalog.products for all to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff())
  with check (org_id = any (identity.my_org_ids()));
create policy catalog_browse on catalog.products for select to authenticated
  using (identity.is_approved_franchisee() and ownership = 'brand' and status = 'live');

create policy skus_owner on catalog.skus for all to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff())
  with check (org_id = any (identity.my_org_ids()));
create policy skus_browse on catalog.skus for select to authenticated
  using (identity.is_approved_franchisee() and exists (select 1 from catalog.products p where p.id = catalog.skus.product_id and p.ownership = 'brand' and p.status = 'live'));

create policy units_owner on catalog.selling_units for all to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff())
  with check (org_id = any (identity.my_org_ids()));
create policy units_browse on catalog.selling_units for select to authenticated
  using (identity.is_approved_franchisee() and exists (select 1 from catalog.products p where p.id = catalog.selling_units.product_id and p.ownership = 'brand' and p.status = 'live'));

-- Inventory: the brand sees its pieces; the franchisee sees pieces it holds. Read-only to apps.
create policy pieces_visible on inventory.pieces for select to authenticated
  using (org_id = any (identity.my_org_ids()) or holder_org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy boxes_visible on inventory.boxes for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff()
         or exists (select 1 from inventory.pieces p where p.box_serial = inventory.boxes.serial and p.holder_org_id = any (identity.my_org_ids())));
create policy scans_visible on inventory.scan_events for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());

-- Ledger: a party sees only its own accounts and the lines on them. No app can write.
create policy accounts_visible on ledger.accounts for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy lines_visible on ledger.journal_lines for select to authenticated
  using (identity.is_qapda_staff() or exists (
    select 1 from ledger.accounts a where a.id = account_id and a.org_id = any (identity.my_org_ids())));
create policy entries_visible on ledger.journal_entries for select to authenticated
  using (identity.is_qapda_staff() or exists (
    select 1 from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id
    where l.entry_id = ledger.journal_entries.id and a.org_id = any (identity.my_org_ids())));

-- Audit: QAPDA staff only.
create policy audit_staff on audit.events for select to authenticated using (identity.is_qapda_staff());

-- Table privileges (row-level security then filters the rows).
grant select on all tables in schema identity, inventory, ledger, audit to authenticated;
grant select, insert, update on catalog.products, catalog.skus, catalog.selling_units to authenticated;
grant select on ledger.account_balances to authenticated;
grant all on all tables in schema identity, catalog, inventory, ledger, audit to service_role;
grant usage on all sequences in schema inventory, ledger, audit to service_role;
