-- Checks for migration 0008: second factor, approvals, roles, invitations, bank changes, KYC formats.
-- Users from checks.sql: a1 brand A owner, b1 brand B owner, f1 franchisee F owner, c1 QAPDA admin.

-- ---------- seed (as the database owner) ----------
insert into auth.users (id, phone) values
  ('00000000-0000-0000-0000-0000000000a2', '919000000002'),  -- will be invited as brand A catalog manager
  ('00000000-0000-0000-0000-0000000000a3', '919000000003'),  -- brand A packing
  ('00000000-0000-0000-0000-0000000000d1', '919000000011'),  -- QAPDA ops
  ('00000000-0000-0000-0000-0000000000e1', '919000000021');  -- new user who registers a brand
insert into identity.memberships (user_id, org_id, role) values
  ('00000000-0000-0000-0000-0000000000a3', '10000000-0000-0000-0000-00000000000a', 'packing'),
  ('00000000-0000-0000-0000-0000000000d1', '10000000-0000-0000-0000-00000000000c', 'qapda_ops');
update config.feature_switches set enabled = true
  where key in ('auth.self_registration', 'auth.team_invites', 'auth.bank_change') and org_id is null;

-- ---------- KYC formats ----------
do $$ begin
  assert identity.gstin_valid('27AAPFU0939F1ZV') and identity.gstin_valid('29AAGCB7383J1Z4'), 'real GSTINs accepted';
  assert not identity.gstin_valid('27AAPFU0939F1ZW'), 'wrong check character refused';
  assert not identity.gstin_valid('27AAPFU0939F1Z'), 'short GSTIN refused';
  assert identity.pan_valid('AAPFU0939F') and not identity.pan_valid('AAPXU0939F'), 'PAN holder-type letter checked';
  raise notice 'ok: GST and PAN formats';
end $$;

set role authenticated;

-- ---------- second factor ----------
-- Brand A owner without the authenticator step: sees nothing, can write nothing.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
do $$ begin
  assert (select count(*) from catalog.products) = 0, 'owner without 2FA sees no products';
  assert (select count(*) from inventory.pieces) = 0, 'owner without 2FA sees no stock';
  assert (select count(*) from ledger.journal_lines) = 0, 'owner without 2FA sees no money';
  assert (identity.my_login_state() ->> 'needs_mfa')::boolean, 'login screen is told to ask for 2FA';
  begin
    insert into catalog.skus (org_id, product_id, code, size, mrp_paise, brand_rate_paise) values
      ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'NO-MFA', 'S', 20000, 10000);
    raise exception 'FAIL: owner without 2FA wrote to the catalog';
  exception when insufficient_privilege then null;
  end;
  raise notice 'ok: money roles see and change nothing without the authenticator';
end $$;

-- Packing user (no 2FA needed): sees brand A stock, cannot edit the catalog (PRD 14.2).
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
do $$ begin
  assert not (identity.my_login_state() ->> 'needs_mfa')::boolean, 'packing is not asked for 2FA';
  assert (select count(*) from inventory.pieces) = 2, 'packing sees brand A pieces';
  begin
    insert into catalog.skus (org_id, product_id, code, size, mrp_paise, brand_rate_paise) values
      ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'PACKER', 'S', 20000, 10000);
    raise exception 'FAIL: packing user edited the catalog';
  exception when insufficient_privilege then null;
  end;
  begin
    perform identity.invite_member('10000000-0000-0000-0000-00000000000a', '919000000099', 'packing');
    raise exception 'FAIL: packing user invited someone';
  exception when raise_exception then
    if sqlerrm like 'FAIL:%' then raise; end if;
  end;
  raise notice 'ok: packing sees stock but cannot edit the catalog or invite';
end $$;

-- ---------- registration and approval ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
do $$ declare new_org uuid; begin
  begin
    perform identity.register_organisation('brand', 'Bad GST Ltd', '{"gstin":"27AAPFU0939F1ZW","pan":"AAPFU0939F","authorised_person":"X"}');
    raise exception 'FAIL: bad GST accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform identity.register_organisation('brand', 'Mismatch Ltd', '{"gstin":"27AAPFU0939F1ZV","pan":"AAGCB7383J","authorised_person":"X"}');
    raise exception 'FAIL: PAN not matching GST accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  new_org := identity.register_organisation('brand', 'Loria Fashions',
    '{"gstin":"27aapfu0939f1zv","pan":"AAPFU0939F","authorised_person":"Ravi Kumar","phone":"919000000021"}');
  perform set_config('qapda.test_org', new_org::text, false);
  raise notice 'ok: registration checks GST, PAN and that they match';
end $$;

-- The new owner must now pass 2FA; with it, sees his pending brand and its KYC, but cannot list products.
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
do $$ declare o uuid := current_setting('qapda.test_org')::uuid; begin
  assert (select status from identity.organisations where id = o) = 'pending', 'new brand waits for approval';
  assert (select count(*) from identity.kyc_applications where org_id = o and status = 'submitted') = 1, 'KYC filed';
  begin
    insert into catalog.products (org_id, ownership, base_code, name, hsn, gst_bps) values (o, 'brand', 'X', 'X', '6109', 500);
    raise exception 'FAIL: pending brand listed a product';
  exception when insufficient_privilege then null;
  end;
  begin
    perform identity.decide_kyc((select id from identity.kyc_applications where org_id = o), 'approved', 'self');
    raise exception 'FAIL: a brand approved itself';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: pending brand cannot act or approve itself';
end $$;

-- QAPDA Ops (with 2FA) rejects without a reason → refused; rejects with a reason; owner resubmits; Ops approves.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000d1', false);
do $$ declare o uuid := current_setting('qapda.test_org')::uuid; app uuid; begin
  select id into app from identity.kyc_applications where org_id = o and status = 'submitted';
  begin
    perform identity.decide_kyc(app, 'rejected', '');
    raise exception 'FAIL: rejected without a reason';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform identity.decide_kyc(app, 'rejected', 'GST certificate missing');
  assert (select status from identity.organisations where id = o) = 'pending', 'still pending after rejection';
  raise notice 'ok: QAPDA Ops rejects with a reason';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
select identity.resubmit_kyc(current_setting('qapda.test_org')::uuid, '{"gstin":"27AAPFU0939F1ZV","documents":["x/gst.pdf"]}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000d1', false);
do $$ declare o uuid := current_setting('qapda.test_org')::uuid; begin
  perform identity.decide_kyc((select id from identity.kyc_applications where org_id = o and status = 'submitted'), 'approved', 'Documents checked');
  assert (select status from identity.organisations where id = o) = 'approved', 'approved by Ops';
  raise notice 'ok: resubmitted KYC approved by QAPDA Ops';
end $$;
-- Ops without 2FA cannot approve anything.
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
do $$ begin
  begin
    perform identity.set_org_status(current_setting('qapda.test_org')::uuid, 'suspended', 'test');
    raise exception 'FAIL: staff acted without 2FA';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: QAPDA staff without 2FA cannot act';
end $$;

-- ---------- team invitations ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
do $$ begin
  begin
    perform identity.invite_member('10000000-0000-0000-0000-00000000000a', '919000000002', 'brand_owner');
    raise exception 'FAIL: owner role created by invitation';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform identity.invite_member('10000000-0000-0000-0000-00000000000a', '919000000002', 'cashier');
    raise exception 'FAIL: franchisee role given in a brand';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform identity.invite_member('10000000-0000-0000-0000-00000000000b', '919000000002', 'packing');
    raise exception 'FAIL: brand A owner invited into brand B';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform identity.invite_member('10000000-0000-0000-0000-00000000000a', '919000000002', 'catalog_manager');
  raise notice 'ok: owner invites only valid roles into his own brand';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a2', false);
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
do $$ begin
  assert identity.accept_my_invitations() = 1, 'invitation accepted on login';
  assert (select count(*) from catalog.products) = 1, 'catalog manager sees brand A products';
  assert (select count(*) from identity.bank_accounts) = 0 and (select count(*) from identity.kyc_applications) = 0,
    'catalog manager sees no bank or KYC details';
  insert into catalog.skus (org_id, product_id, code, size, mrp_paise, brand_rate_paise) values
    ('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'CLN-TRK-WHT-S', 'S', 20000, 10000);
  raise notice 'ok: invited catalog manager can list products, cannot see bank or KYC';
end $$;
-- Owner removes him: access ends immediately.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select identity.remove_member('10000000-0000-0000-0000-00000000000a', '00000000-0000-0000-0000-0000000000a2', 'catalog_manager');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a2', false);
select set_config('request.jwt.claims', '{"aal":"aal1"}', false);
do $$ begin
  assert (select count(*) from catalog.products) = 0, 'removed member sees nothing at once';
  raise notice 'ok: removed team member loses access immediately';
end $$;

-- ---------- bank details ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claims', '{"aal":"aal2","amr":[{"method":"totp","timestamp":1}]}', false);
do $$ begin
  begin
    perform identity.set_bank_account('10000000-0000-0000-0000-00000000000a', 'Colin', '123456789012', 'HDFC0001234');
    raise exception 'FAIL: bank changed without a fresh authenticator check';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: stale authenticator check refused for bank change';
end $$;
select set_config('request.jwt.claims',
  jsonb_build_object('aal', 'aal2', 'amr', jsonb_build_array(jsonb_build_object('method', 'totp', 'timestamp', extract(epoch from now())::bigint)))::text, false);
do $$ declare starts timestamptz; begin
  starts := identity.set_bank_account('10000000-0000-0000-0000-00000000000a', 'Colin Innerwear', '1234 5678 9012', 'hdfc0001234');
  assert starts > now() + interval '23 hours 59 minutes', 'new account active only after 24 hours';
  assert (select count(*) from identity.bank_accounts) = 1, 'owner sees the bank row';
  begin
    update identity.bank_accounts set ifsc = 'ICIC0001234';
    raise exception 'FAIL: bank row edited';
  exception when insufficient_privilege then null;
  end;
  raise notice 'ok: bank change needs a fresh authenticator check and waits 24 hours';
end $$;
reset role;
do $$ begin
  assert (identity.payout_account('10000000-0000-0000-0000-00000000000a')) is null, 'no payout account during the 24-hour hold';
  assert (select count(*) from audit.events where action = 'bank_change') = 1, 'bank change audited';
  assert (select count(*) from audit.events where action in ('kyc_approved', 'kyc_rejected', 'invite', 'member_remove')) = 4,
    'approvals, invitations and removals audited';
  raise notice 'ok: payouts wait for the cooling period; changes are audited';
end $$;

-- ---------- authenticator lockout hook ----------
do $$ declare r jsonb; i int; uid uuid := '00000000-0000-0000-0000-0000000000a1'; begin
  for i in 1..5 loop
    r := identity.mfa_verification_attempt_hook(jsonb_build_object('user_id', uid, 'valid', false));
    assert r ->> 'decision' = 'continue', 'first five wrong codes are just wrong';
  end loop;
  r := identity.mfa_verification_attempt_hook(jsonb_build_object('user_id', uid, 'valid', true));
  assert r ->> 'decision' = 'reject', 'sixth attempt locked, even with the right code';
  raise notice 'ok: 5 wrong authenticator codes lock the user for 15 minutes';
end $$;

-- ---------- apps cannot touch the attempts table or call the hooks ----------
set role authenticated;
do $$ begin
  begin
    perform count(*) from identity.mfa_attempts;
    raise exception 'FAIL: app read the attempts table';
  exception when insufficient_privilege then null;
  end;
  begin
    perform identity.mfa_verification_attempt_hook('{}');
    raise exception 'FAIL: app called the auth hook';
  exception when insufficient_privilege then null;
  end;
  begin
    perform identity.payout_account('10000000-0000-0000-0000-00000000000a');
    raise exception 'FAIL: app read the payout account';
  exception when insufficient_privilege then null;
  end;
  raise notice 'ok: hooks, attempts and payout account are closed to apps';
end $$;
reset role;
