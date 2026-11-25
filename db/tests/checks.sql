-- Database checks: isolation between organisations, the 50% brand-rate cap, and the
-- append-only, always-balanced ledger. Each check raises an error if it fails.

-- ---------- seed (as the database owner) ----------
insert into auth.users (id) values
  ('00000000-0000-0000-0000-0000000000a1'), -- brand A owner
  ('00000000-0000-0000-0000-0000000000b1'), -- brand B owner
  ('00000000-0000-0000-0000-0000000000f1'), -- franchisee F owner
  ('00000000-0000-0000-0000-0000000000c1'); -- QAPDA admin

insert into identity.organisations (id, kind, name, status) values
  ('10000000-0000-0000-0000-00000000000a', 'brand', 'Brand A', 'approved'),
  ('10000000-0000-0000-0000-00000000000b', 'brand', 'Brand B', 'approved'),
  ('10000000-0000-0000-0000-00000000000f', 'franchisee', 'Franchisee F', 'approved'),
  ('10000000-0000-0000-0000-00000000000c', 'qapda', 'QAPDA', 'approved');

insert into identity.memberships (user_id, org_id, role) values
  ('00000000-0000-0000-0000-0000000000a1', '10000000-0000-0000-0000-00000000000a', 'brand_owner'),
  ('00000000-0000-0000-0000-0000000000b1', '10000000-0000-0000-0000-00000000000b', 'brand_owner'),
  ('00000000-0000-0000-0000-0000000000f1', '10000000-0000-0000-0000-00000000000f', 'franchisee_owner'),
  ('00000000-0000-0000-0000-0000000000c1', '10000000-0000-0000-0000-00000000000c', 'qapda_admin');

insert into catalog.products (id, org_id, ownership, base_code, name, hsn, gst_bps, status) values
  ('20000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000a', 'brand', 'CLN-TRK', 'Colin Classic Trunk', '6107', 500, 'live'),
  ('20000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b', 'brand', 'BB-VST', 'Brand B Vest', '6109', 500, 'draft');

-- MRPs already approved by QAPDA (since migration 0011 a SKU starts 'pending').
insert into catalog.skus (id, org_id, product_id, code, colour, size, mrp_paise, brand_rate_paise, mrp_status) values
  ('30000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'CLN-TRK-WHT-M', 'White', 'M', 20000, 10000, 'approved'),
  ('30000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b', '20000000-0000-0000-0000-00000000000b', 'BB-VST-BLK-L', 'Black', 'L', 30000, 14000, 'approved');

insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
  ('AAAAAAAAA2', '10000000-0000-0000-0000-00000000000a', '30000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000f', 'received', now()),
  ('AAAAAAAAA3', '10000000-0000-0000-0000-00000000000a', '30000000-0000-0000-0000-00000000000a', null, 'printed', null);

insert into ledger.accounts (id, org_id, kind) values
  ('40000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000a', 'brand_payable'),
  ('40000000-0000-0000-0000-00000000000b', '10000000-0000-0000-0000-00000000000b', 'brand_payable'),
  ('40000000-0000-0000-0000-00000000000f', '10000000-0000-0000-0000-00000000000f', 'stock_clearing');

-- A balanced entry (day-30 close for brand A) commits.
begin;
insert into ledger.journal_entries (id, kind, occurred_at, idempotency_key) values
  ('50000000-0000-0000-0000-000000000001', 'piece_day30_close', now(), 'day30:AAAAAAAAA2');
insert into ledger.journal_lines (entry_id, account_id, side, paise) values
  ('50000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-00000000000f', 'debit', 10000),
  ('50000000-0000-0000-0000-000000000001', '40000000-0000-0000-0000-00000000000a', 'credit', 10000);
commit;

-- A balanced entry for brand B.
begin;
insert into ledger.journal_entries (id, kind, occurred_at, idempotency_key) values
  ('50000000-0000-0000-0000-000000000002', 'piece_day30_close', now(), 'day30:B');
insert into ledger.journal_lines (entry_id, account_id, side, paise) values
  ('50000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-00000000000f', 'debit', 14000),
  ('50000000-0000-0000-0000-000000000002', '40000000-0000-0000-0000-00000000000b', 'credit', 14000);
commit;

-- ---------- ledger rules ----------
do $$ begin
  begin
    -- unbalanced entry must fail at commit (forced here with set constraints immediate)
    set constraints all immediate;
    insert into ledger.journal_entries (id, kind, occurred_at, idempotency_key) values
      ('50000000-0000-0000-0000-000000000009', 'payout', now(), 'bad');
    insert into ledger.journal_lines (entry_id, account_id, side, paise) values
      ('50000000-0000-0000-0000-000000000009', '40000000-0000-0000-0000-00000000000a', 'debit', 500);
    raise exception 'FAIL: unbalanced entry was accepted';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    raise notice 'ok: unbalanced entry refused (%)', sqlerrm;
  end;
end $$;

do $$ begin
  begin
    update ledger.journal_lines set paise = 1 where entry_id = '50000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: ledger line was edited';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    raise notice 'ok: ledger edit refused';
  end;
  begin
    delete from ledger.journal_entries where id = '50000000-0000-0000-0000-000000000001';
    raise exception 'FAIL: ledger entry was deleted';
  exception when others then
    if sqlerrm like 'FAIL:%' then raise; end if;
    raise notice 'ok: ledger delete refused';
  end;
  begin
    insert into ledger.journal_entries (kind, occurred_at, idempotency_key) values ('payout', now(), 'day30:AAAAAAAAA2');
    raise exception 'FAIL: duplicate idempotency key accepted';
  exception when unique_violation then
    raise notice 'ok: same event cannot be posted twice';
  end;
end $$;

-- ---------- brand rate cap ----------
do $$ begin
  begin
    insert into catalog.skus (org_id, product_id, code, size, mrp_paise, brand_rate_paise) values
      ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'CLN-TRK-WHT-L', 'L', 20000, 10001);
    raise exception 'FAIL: brand rate above 50%% of MRP accepted';
  exception when check_violation then
    raise notice 'ok: brand rate above 50%% of MRP refused';
  end;
end $$;

-- ---------- isolation: brand A ----------
grant usage on schema catalog to authenticated;
-- These users passed the authenticator app (second factor), required for their roles since migration 0008.
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  assert (select count(*) from catalog.products) = 1, 'brand A should see only its own product';
  assert (select count(*) from catalog.skus where org_id = '10000000-0000-0000-0000-00000000000b') = 0, 'brand A must not see brand B SKUs or rates';
  assert (select count(*) from inventory.pieces) = 2, 'brand A sees its own pieces';
  assert (select count(*) from ledger.journal_lines) = 1, 'brand A sees only the line on its own account';
  assert (select balance_paise from ledger.account_balances) = 10000, 'brand A balance ₹100';
  assert (select count(*) from ledger.journal_entries) = 1, 'brand A sees only entries touching its account';
  assert (select count(*) from audit.events) = 0, 'audit is staff only';
  raise notice 'ok: brand A isolated';
end $$;
do $$ begin
  begin
    insert into catalog.skus (org_id, product_id, code, size, mrp_paise, brand_rate_paise) values
      ('10000000-0000-0000-0000-00000000000b', '20000000-0000-0000-0000-00000000000b', 'HACK', 'M', 20000, 5000);
    raise exception 'FAIL: brand A wrote into brand B catalog';
  exception when insufficient_privilege or check_violation then
    raise notice 'ok: brand A cannot write into brand B catalog';
  end;
  begin
    insert into ledger.journal_entries (kind, occurred_at, idempotency_key) values ('payout', now(), 'app-write');
    raise exception 'FAIL: app wrote to the ledger';
  exception when insufficient_privilege then
    raise notice 'ok: apps cannot write to the ledger';
  end;
end $$;

-- ---------- isolation: franchisee F ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from catalog.products) = 1, 'franchisee sees live brand products only';
  assert (select code from catalog.skus) = 'CLN-TRK-WHT-M', 'franchisee sees the live SKU, not brand B draft';
  assert (select count(*) from inventory.pieces) = 1, 'franchisee sees only the piece it holds';
  assert (select count(*) from ledger.accounts) = 1, 'franchisee sees only its own account';
  raise notice 'ok: franchisee F isolated';
end $$;

-- ---------- QAPDA admin ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert (select count(*) from catalog.products) = 2, 'admin sees all products';
  assert (select count(*) from ledger.journal_entries) = 2, 'admin sees all entries';
  raise notice 'ok: QAPDA admin sees everything';
end $$;

-- ---------- nobody logged in ----------
select set_config('request.jwt.claim.sub', '', false);
do $$ begin
  assert (select count(*) from catalog.products) = 0, 'no login, no data';
  assert (select count(*) from ledger.journal_lines) = 0, 'no login, no money';
  raise notice 'ok: anonymous sees nothing';
end $$;
reset role;
