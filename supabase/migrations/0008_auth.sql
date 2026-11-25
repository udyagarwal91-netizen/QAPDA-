-- 0008 Login, roles and KYC (specs/auth, PRD 3.1, 14.1–14.2, 23; decision 0005).
-- Additive: new tables and functions; existing access functions and catalog policies are replaced by stricter
-- versions (second factor for money roles, writes only by approved organisations and the right roles).

-- ---------------------------------------------------------------------------------------------------------
-- Who needs the second factor (authenticator app). Without it these roles see no data at all.
create or replace function identity.mfa_roles() returns text[]
language sql immutable set search_path = '' as $$
  select array['qapda_admin', 'qapda_ops', 'brand_owner', 'accounts', 'franchisee_owner']
$$;

-- Has this login passed the authenticator app? (Supabase puts 'aal2' in the token after a TOTP check.)
create or replace function identity.has_mfa() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
$$;

-- Memberships that count for this login: roles needing the second factor count only after it.
create or replace function identity.my_active_memberships()
returns table (org_id uuid, role text)
language sql stable security definer set search_path = '' as $$
  select m.org_id, m.role from identity.memberships m
  where m.user_id = auth.uid()
    and (m.role <> all (identity.mfa_roles()) or identity.has_mfa())
$$;

-- Replaces 0001: organisations visible to this login.
create or replace function identity.my_org_ids() returns uuid[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(distinct a.org_id), '{}') from identity.my_active_memberships() a
$$;

create or replace function identity.is_qapda_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from identity.my_active_memberships() a where a.role in ('qapda_admin', 'qapda_ops'))
$$;

create or replace function identity.is_approved_franchisee() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from identity.my_active_memberships() a join identity.organisations o on o.id = a.org_id
                 where o.kind = 'franchisee' and o.status = 'approved')
$$;

-- Can this login act for the organisation in one of these roles? Only approved organisations can act.
create or replace function identity.can_act(target uuid, roles text[]) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from identity.my_active_memberships() a join identity.organisations o on o.id = a.org_id
                 where a.org_id = target and a.role = any (roles) and o.status = 'approved')
$$;

-- What the login screen needs before the second factor: does this user need it, and what do they belong to?
create or replace function identity.my_login_state() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'needs_mfa', exists (select 1 from identity.memberships m where m.user_id = auth.uid() and m.role = any (identity.mfa_roles())),
    'has_mfa', identity.has_mfa(),
    'memberships', coalesce((select jsonb_agg(jsonb_build_object('org_id', o.id, 'org_name', o.name, 'kind', o.kind,
                                                                  'status', o.status, 'role', m.role) order by o.name, m.role)
                             from identity.memberships m join identity.organisations o on o.id = m.org_id
                             where m.user_id = auth.uid()), '[]'::jsonb))
$$;

-- ---------------------------------------------------------------------------------------------------------
-- KYC format checks (repeated in core/auth). GSTIN check character: official mod-36 scheme.
create or replace function identity.gstin_valid(g text) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
  chars constant text := '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  s int := 0; p int; i int;
begin
  if g is null or g !~ '^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$' then return false; end if;
  for i in 1..14 loop
    p := (strpos(chars, substr(g, i, 1)) - 1) * (case when i % 2 = 1 then 1 else 2 end);
    s := s + p / 36 + p % 36;
  end loop;
  return substr(chars, (36 - s % 36) % 36 + 1, 1) = substr(g, 15, 1);
end $$;

create or replace function identity.pan_valid(p text) returns boolean
language sql immutable set search_path = '' as $$
  select p ~ '^[A-Z]{3}[ABCFGHJLPT][A-Z][0-9]{4}[A-Z]$'
$$;

-- ---------------------------------------------------------------------------------------------------------
-- KYC applications: one row per submission; a rejected brand fixes and submits again (new row).
create table identity.kyc_applications (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references identity.organisations(id),
  submitted_by  uuid not null,
  submitted_at  timestamptz not null default now(),
  details       jsonb not null,            -- legal name, GSTIN, PAN, authorised person, contact, address
  documents     text[] not null default '{}',  -- paths in the private 'kyc-documents' storage bucket
  status        text not null default 'submitted' check (status in ('submitted', 'approved', 'rejected')),
  decided_by    uuid,
  decided_at    timestamptz,
  note          text
);
create index kyc_org_idx on identity.kyc_applications (org_id, submitted_at desc);
create index kyc_queue_idx on identity.kyc_applications (submitted_at) where status = 'submitted';

-- Bank accounts: never edited. A change is a new row that becomes active 24 hours later (PRD 23).
create table identity.bank_accounts (
  id              uuid primary key default gen_random_uuid(),
  org_id          uuid not null references identity.organisations(id),
  holder_name     text not null,
  account_number  text not null check (account_number ~ '^[0-9]{9,18}$'),
  ifsc            text not null check (ifsc ~ '^[A-Z]{4}0[A-Z0-9]{6}$'),
  added_by        uuid not null,
  added_at        timestamptz not null default now(),
  active_from     timestamptz not null
);
create index bank_org_idx on identity.bank_accounts (org_id, active_from desc);
create trigger bank_no_change before update or delete on identity.bank_accounts
  for each row execute function ledger.refuse_change();

-- The account payouts go to right now: the latest one whose cooling period has passed. Server jobs only.
create or replace function identity.payout_account(target uuid) returns identity.bank_accounts
language sql stable security definer set search_path = '' as $$
  select b.* from identity.bank_accounts b
  where b.org_id = target and b.active_from <= now()
  order by b.active_from desc limit 1
$$;

-- Team invitations by phone number (E.164 without '+', e.g. 919876543210).
create table identity.invitations (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references identity.organisations(id),
  phone        text not null check (phone ~ '^91[6-9][0-9]{9}$'),
  role         text not null,
  invited_by   uuid not null,
  invited_at   timestamptz not null default now(),
  accepted_at  timestamptz,
  revoked_at   timestamptz
);
create unique index invitation_open_once on identity.invitations (org_id, phone, role)
  where accepted_at is null and revoked_at is null;

-- Authenticator-code attempts, for the 5-strikes lock (written only by the Supabase auth hook below).
create table identity.mfa_attempts (
  id       bigint generated always as identity primary key,
  user_id  uuid not null,
  valid    boolean not null,
  at       timestamptz not null default now()
);
create index mfa_attempts_idx on identity.mfa_attempts (user_id, at desc);

-- ---------------------------------------------------------------------------------------------------------
-- Row-level security for the new tables. Apps read; all writes go through the functions below.
alter table identity.kyc_applications enable row level security;
alter table identity.bank_accounts    enable row level security;
alter table identity.invitations      enable row level security;
alter table identity.mfa_attempts     enable row level security;

create policy kyc_visible on identity.kyc_applications for select to authenticated
  using (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
         where a.org_id = kyc_applications.org_id and a.role in ('brand_owner', 'franchisee_owner')));
create policy bank_visible on identity.bank_accounts for select to authenticated
  using (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
         where a.org_id = bank_accounts.org_id and a.role in ('brand_owner', 'franchisee_owner', 'accounts')));
create policy invitations_visible on identity.invitations for select to authenticated
  using (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
         where a.org_id = invitations.org_id and a.role in ('brand_owner', 'franchisee_owner')));
-- mfa_attempts: no policy → no app can read or write it.

grant select on identity.kyc_applications, identity.bank_accounts, identity.invitations to authenticated;
grant all on identity.kyc_applications, identity.bank_accounts, identity.invitations, identity.mfa_attempts to service_role;

-- Catalog writes (replaces the 0006 write rules): only approved organisations, and only the roles that list products
-- (PRD 14.2: Brand Owner and Catalog Manager; a franchisee owner for his own products). Reads are unchanged.
drop policy catalog_owner on catalog.products;
create policy catalog_owner_read on catalog.products for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy catalog_owner_write on catalog.products for insert to authenticated
  with check (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']));
create policy catalog_owner_update on catalog.products for update to authenticated
  using (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']))
  with check (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']));

drop policy skus_owner on catalog.skus;
create policy skus_owner_read on catalog.skus for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy skus_owner_write on catalog.skus for insert to authenticated
  with check (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']));
create policy skus_owner_update on catalog.skus for update to authenticated
  using (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']))
  with check (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']));

drop policy units_owner on catalog.selling_units;
create policy units_owner_read on catalog.selling_units for select to authenticated
  using (org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());
create policy units_owner_write on catalog.selling_units for insert to authenticated
  with check (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']));
create policy units_owner_update on catalog.selling_units for update to authenticated
  using (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']))
  with check (identity.can_act(org_id, array['brand_owner', 'catalog_manager', 'franchisee_owner']));

-- ---------------------------------------------------------------------------------------------------------
-- Actions. Each checks who is calling, writes the change and an audit event. Apps call these, never the tables.

create or replace function identity.audit(target_org uuid, act text, tgt text, before_v jsonb, after_v jsonb)
returns void language sql security definer set search_path = '' as $$
  insert into audit.events (org_id, user_id, via, action, target, before, after)
  values (target_org, auth.uid(), 'app', act, tgt, before_v, after_v)
$$;

-- Register a brand or franchisee: creates the organisation (pending), makes the caller its owner, files KYC.
create or replace function identity.register_organisation(org_kind text, org_name text, kyc jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  new_id uuid;
  g text := upper(coalesce(kyc ->> 'gstin', ''));
  p text := upper(coalesce(kyc ->> 'pan', ''));
begin
  if auth.uid() is null then raise exception 'Please log in first'; end if;
  if not config.switch_on('auth.self_registration') then raise exception 'Registration is not open yet'; end if;
  if org_kind not in ('brand', 'franchisee') then raise exception 'Unknown organisation type'; end if;
  if coalesce(trim(org_name), '') = '' then raise exception 'Name is required'; end if;
  if not identity.gstin_valid(g) then raise exception 'GST number is not valid'; end if;
  if not identity.pan_valid(p) then raise exception 'PAN is not valid'; end if;
  if substr(g, 3, 10) <> p then raise exception 'PAN does not match the GST number'; end if;
  if coalesce(trim(kyc ->> 'authorised_person'), '') = '' then raise exception 'Authorised person is required'; end if;

  insert into identity.organisations (kind, name, gstin, pan, status)
    values (org_kind, trim(org_name), g, p, 'pending') returning id into new_id;
  insert into identity.memberships (user_id, org_id, role)
    values (auth.uid(), new_id, case org_kind when 'brand' then 'brand_owner' else 'franchisee_owner' end);
  insert into identity.kyc_applications (org_id, submitted_by, details, documents)
    values (new_id, auth.uid(), kyc || jsonb_build_object('gstin', g, 'pan', p),
            coalesce(array(select jsonb_array_elements_text(kyc -> 'documents')), '{}'));
  perform identity.audit(new_id, 'register', 'identity.organisations:' || new_id, null,
                         jsonb_build_object('kind', org_kind, 'name', org_name));
  return new_id;
end $$;

-- A rejected organisation fixes its details and submits again.
create or replace function identity.resubmit_kyc(target uuid, kyc jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare app_id uuid;
begin
  if not exists (select 1 from identity.my_active_memberships() a
                 where a.org_id = target and a.role in ('brand_owner', 'franchisee_owner')) then
    raise exception 'Only the owner can submit KYC';
  end if;
  if exists (select 1 from identity.kyc_applications k where k.org_id = target and k.status = 'submitted') then
    raise exception 'KYC is already waiting for review';
  end if;
  if (select status from identity.organisations where id = target) <> 'pending' then
    raise exception 'Only a pending organisation can resubmit KYC';
  end if;
  insert into identity.kyc_applications (org_id, submitted_by, details, documents)
    values (target, auth.uid(), kyc, coalesce(array(select jsonb_array_elements_text(kyc -> 'documents')), '{}'))
    returning id into app_id;
  perform identity.audit(target, 'kyc_resubmit', 'identity.kyc_applications:' || app_id, null, kyc);
  return app_id;
end $$;

-- QAPDA Admin or Ops approves or rejects (decision 0005). A note is required to reject.
create or replace function identity.decide_kyc(application uuid, decision text, decision_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare app identity.kyc_applications;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can approve or reject'; end if;
  if decision not in ('approved', 'rejected') then raise exception 'Decision must be approved or rejected'; end if;
  if decision = 'rejected' and coalesce(trim(decision_note), '') = '' then raise exception 'Give a reason for rejecting'; end if;
  select * into app from identity.kyc_applications where id = application for update;
  if app.id is null then raise exception 'Application not found'; end if;
  if app.status <> 'submitted' then raise exception 'Application was already decided'; end if;
  update identity.kyc_applications
    set status = decision, decided_by = auth.uid(), decided_at = now(), note = decision_note
    where id = application;
  if decision = 'approved' then
    update identity.organisations set status = 'approved' where id = app.org_id;
  end if;
  perform identity.audit(app.org_id, 'kyc_' || decision, 'identity.kyc_applications:' || application,
                         jsonb_build_object('status', 'submitted'), jsonb_build_object('status', decision, 'note', decision_note));
end $$;

-- QAPDA staff suspend or reinstate an organisation (it can still log in and see its status, but not act).
create or replace function identity.set_org_status(target uuid, new_status text, reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare old_status text;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change an organisation''s status'; end if;
  if new_status not in ('approved', 'suspended', 'exited') then raise exception 'Unknown status'; end if;
  if coalesce(trim(reason), '') = '' then raise exception 'Give a reason'; end if;
  select status into old_status from identity.organisations where id = target for update;
  update identity.organisations set status = new_status where id = target;
  perform identity.audit(target, 'org_status', 'identity.organisations:' || target,
                         jsonb_build_object('status', old_status), jsonb_build_object('status', new_status, 'reason', reason));
end $$;

-- The owner invites a team member by phone. Owners are not created by invitation.
create or replace function identity.invite_member(target uuid, phone_e164 text, member_role text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare inv_id uuid; k text;
begin
  if not config.switch_on('auth.team_invites') then raise exception 'Team invitations are not open yet'; end if;
  if not exists (select 1 from identity.my_active_memberships() a
                 where a.org_id = target and a.role in ('brand_owner', 'franchisee_owner')) then
    raise exception 'Only the owner can invite team members';
  end if;
  select kind into k from identity.organisations where id = target and status in ('pending', 'approved');
  if k is null then raise exception 'This organisation cannot add team members'; end if;
  if not ((k = 'brand' and member_role in ('catalog_manager', 'packing', 'accounts', 'returns_desk'))
       or (k = 'franchisee' and member_role in ('cashier', 'delivery_boy'))) then
    raise exception 'That role does not exist for this organisation';
  end if;
  insert into identity.invitations (org_id, phone, role, invited_by)
    values (target, phone_e164, member_role, auth.uid()) returning id into inv_id;
  perform identity.audit(target, 'invite', 'identity.invitations:' || inv_id, null,
                         jsonb_build_object('phone', phone_e164, 'role', member_role));
  return inv_id;
end $$;

create or replace function identity.revoke_invitation(invitation uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare inv identity.invitations;
begin
  select * into inv from identity.invitations where id = invitation;
  if inv.id is null or not exists (select 1 from identity.my_active_memberships() a
     where a.org_id = inv.org_id and a.role in ('brand_owner', 'franchisee_owner')) then
    raise exception 'Only the owner can cancel an invitation';
  end if;
  update identity.invitations set revoked_at = now() where id = invitation and accepted_at is null and revoked_at is null;
  perform identity.audit(inv.org_id, 'invite_revoke', 'identity.invitations:' || invitation, null, null);
end $$;

-- After login: turn open invitations for this phone number into memberships.
create or replace function identity.accept_my_invitations() returns int
language plpgsql security definer set search_path = '' as $$
declare my_phone text; n int := 0; inv record;
begin
  select u.phone into my_phone from auth.users u where u.id = auth.uid();
  if my_phone is null then return 0; end if;
  for inv in select * from identity.invitations i
             where i.phone = my_phone and i.accepted_at is null and i.revoked_at is null for update loop
    insert into identity.memberships (user_id, org_id, role) values (auth.uid(), inv.org_id, inv.role)
      on conflict do nothing;
    update identity.invitations set accepted_at = now() where id = inv.id;
    perform identity.audit(inv.org_id, 'invite_accept', 'identity.invitations:' || inv.id, null, jsonb_build_object('role', inv.role));
    n := n + 1;
  end loop;
  return n;
end $$;

-- The owner removes a team member's role. Access ends at once: every data rule reads memberships live.
create or replace function identity.remove_member(target uuid, member uuid, member_role text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from identity.my_active_memberships() a
                 where a.org_id = target and a.role in ('brand_owner', 'franchisee_owner')) then
    raise exception 'Only the owner can remove team members';
  end if;
  if member_role in ('brand_owner', 'franchisee_owner') then raise exception 'The owner cannot be removed here — ask QAPDA'; end if;
  delete from identity.memberships where org_id = target and user_id = member and role = member_role;
  perform identity.audit(target, 'member_remove', 'identity.memberships:' || member, jsonb_build_object('role', member_role), null);
end $$;

-- Team list for owners (memberships plus phone numbers).
create or replace function identity.team(target uuid)
returns table (user_id uuid, phone text, role text, added_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select m.user_id, u.phone, m.role, m.created_at from identity.memberships m join auth.users u on u.id = m.user_id
  where m.org_id = target and (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
        where a.org_id = target and a.role in ('brand_owner', 'franchisee_owner')))
  order by m.created_at
$$;

-- Bank details: owner only, second factor passed within the last 10 minutes, active 24 hours later (PRD 23).
create or replace function identity.set_bank_account(target uuid, holder text, account text, bank_ifsc text)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare fresh boolean; starts timestamptz := now() + interval '24 hours';
begin
  if not config.switch_on('auth.bank_change') then raise exception 'Bank changes are not open yet'; end if;
  if not exists (select 1 from identity.my_active_memberships() a
                 where a.org_id = target and a.role in ('brand_owner', 'franchisee_owner')) then
    raise exception 'Only the owner can change bank details';
  end if;
  select exists (select 1 from jsonb_array_elements(coalesce(auth.jwt() -> 'amr', '[]'::jsonb)) e
                 where e ->> 'method' = 'totp' and (e ->> 'timestamp')::bigint >= extract(epoch from now()) - 600)
    into fresh;
  if not fresh then raise exception 'Confirm with your authenticator app again before changing bank details'; end if;
  insert into identity.bank_accounts (org_id, holder_name, account_number, ifsc, added_by, active_from)
    values (target, trim(holder), regexp_replace(account, '[\s-]', '', 'g'), upper(trim(bank_ifsc)), auth.uid(), starts);
  perform identity.audit(target, 'bank_change', 'identity.bank_accounts:' || target, null,
                         jsonb_build_object('ifsc', upper(trim(bank_ifsc)), 'account_last4', right(account, 4), 'active_from', starts));
  return starts;
end $$;

-- Every view of a KYC document is logged (PRD 23). Called by the app before it creates the 5-minute link.
create or replace function identity.log_kyc_document_view(target uuid, path text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
          where a.org_id = target and a.role in ('brand_owner', 'franchisee_owner'))) then
    raise exception 'Not allowed';
  end if;
  perform identity.audit(target, 'kyc_document_view', path, null, null);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Supabase auth hooks (switched on in the project's auth settings).

-- Authenticator code attempts: after 5 wrong codes in 15 minutes the user is locked for 15 minutes (spec, PRD 23).
create or replace function identity.mfa_verification_attempt_hook(event jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare uid uuid := (event ->> 'user_id')::uuid; ok boolean := (event ->> 'valid')::boolean; fails int;
begin
  select count(*) into fails from identity.mfa_attempts a
    where a.user_id = uid and not a.valid and a.at > now() - interval '15 minutes';
  if fails >= 5 then
    return jsonb_build_object('decision', 'reject', 'message', 'Too many wrong codes. Locked for 15 minutes.');
  end if;
  insert into identity.mfa_attempts (user_id, valid) values (uid, ok);
  return jsonb_build_object('decision', 'continue');
end $$;

-- SMS sending: until MSG91 is live, no real SMS goes out. Test numbers (fixed OTP in the auth settings) never reach
-- this hook; any other number is told SMS is not live yet.
create or replace function identity.send_sms_hook(event jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  return jsonb_build_object('error', jsonb_build_object('http_code', 503,
    'message', 'SMS login is not live yet. Use a test number, or wait for MSG91.'));
end $$;

do $$ begin
  if exists (select 1 from pg_roles where rolname = 'supabase_auth_admin') then
    grant usage on schema identity, config to supabase_auth_admin;
    grant execute on function identity.mfa_verification_attempt_hook(jsonb), identity.send_sms_hook(jsonb) to supabase_auth_admin;
    grant select, insert on identity.mfa_attempts to supabase_auth_admin;
    grant usage on all sequences in schema identity to supabase_auth_admin;
  end if;
end $$;
revoke execute on function identity.mfa_verification_attempt_hook(jsonb), identity.send_sms_hook(jsonb) from public;

-- Function access for logged-in users (each function checks the caller itself).
revoke execute on all functions in schema identity from public;
grant execute on function
  identity.my_org_ids(), identity.is_qapda_staff(), identity.is_approved_franchisee(), identity.has_mfa(),
  identity.mfa_roles(), identity.my_active_memberships(), identity.can_act(uuid, text[]), identity.my_login_state(),
  identity.gstin_valid(text), identity.pan_valid(text),
  identity.register_organisation(text, text, jsonb), identity.resubmit_kyc(uuid, jsonb),
  identity.decide_kyc(uuid, text, text), identity.set_org_status(uuid, text, text),
  identity.invite_member(uuid, text, text), identity.revoke_invitation(uuid), identity.accept_my_invitations(),
  identity.remove_member(uuid, uuid, text), identity.team(uuid), identity.set_bank_account(uuid, text, text, text),
  identity.log_kyc_document_view(uuid, text)
  to authenticated;
-- Server jobs (payouts) read the payout account; no app can.
grant execute on all functions in schema identity to service_role;

-- ---------------------------------------------------------------------------------------------------------
-- Private storage for KYC documents: files under '<org id>/...'; owners upload, owners and QAPDA staff read.
-- Links are created by the app with a 5-minute expiry after logging the view.
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public) values ('kyc-documents', 'kyc-documents', false) on conflict (id) do nothing;
    execute $p$ create policy kyc_docs_upload on storage.objects for insert to authenticated
      with check (bucket_id = 'kyc-documents' and exists (select 1 from identity.my_active_memberships() a
        where a.org_id::text = (storage.foldername(name))[1] and a.role in ('brand_owner', 'franchisee_owner'))) $p$;
    execute $p$ create policy kyc_docs_read on storage.objects for select to authenticated
      using (bucket_id = 'kyc-documents' and (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
        where a.org_id::text = (storage.foldername(name))[1] and a.role in ('brand_owner', 'franchisee_owner')))) $p$;
  end if;
end $$;

-- Feature switches for this slice (all off).
insert into config.feature_switches (key, org_id, enabled, note) values
  ('auth.self_registration', null, false, 'Brand Panel / Store OS: brands and franchisees register and file KYC'),
  ('auth.team_invites',      null, false, 'Owners invite team members by phone'),
  ('auth.bank_change',       null, false, 'Owners change bank details (2FA + 24-hour hold)');
