-- 0013 Franchisee fee by bank transfer (PRD 3.1, 18.1, 18.3, 20; decision 0009). Additive.
-- The shop owner pays the fee into QAPDA's bank account and enters the bank reference (UTR); QAPDA staff check the
-- bank statement and confirm. Confirming posts the ledger entry `franchisee_fee_paid` (core/ledger postings.ts):
--   debit escrow_cash (QAPDA's held money) / credit franchisee_fee_held (the franchisee).
-- MONEY CODE (ledger posting): needs a separate fresh review before merge (CLAUDE.md rule 8).

-- ---------------------------------------------------------------------------------------------------------
-- QAPDA settings shown in the apps, e.g. the bank account franchisees pay into. Staff change them.
create table config.settings (
  key         text primary key,
  value       jsonb not null,
  updated_by  uuid,
  updated_at  timestamptz not null default now()
);
alter table config.settings enable row level security;
create policy settings_visible on config.settings for select to authenticated using (true);
grant select on config.settings to authenticated;
grant all on config.settings to service_role;

create or replace function config.set_setting(setting_key text, setting_value jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare old jsonb;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can change settings'; end if;
  if setting_key not in ('qapda_bank_account') then raise exception 'Unknown setting'; end if;
  if setting_key = 'qapda_bank_account' and not (setting_value ? 'account_name' and setting_value ? 'account_number' and setting_value ? 'ifsc') then
    raise exception 'Bank details need account name, account number and IFSC';
  end if;
  select value into old from config.settings where key = setting_key;
  insert into config.settings (key, value, updated_by) values (setting_key, setting_value, auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  perform identity.audit(null, 'setting_change', 'config.settings:' || setting_key, old, setting_value);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Fee payments the franchisee says he made. Never deleted; a wrong one is rejected with a reason.
create table franchise.fee_claims (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null references identity.organisations(id),   -- the franchisee
  tier_id           uuid not null references franchise.fee_tiers(id),
  kind              text not null check (kind in ('join', 'upgrade')),
  amount_paise      bigint not null check (amount_paise > 0),
  method            text not null default 'bank_transfer' check (method in ('bank_transfer')),
  utr               text not null check (utr ~ '^[A-Z0-9]{8,22}$'),
  paid_on           date not null,
  claimed_by        uuid not null,
  claimed_at        timestamptz not null default now(),
  status            text not null default 'submitted' check (status in ('submitted', 'confirmed', 'rejected')),
  decided_by        uuid,
  decided_at        timestamptz,
  note              text,
  journal_entry_id  uuid references ledger.journal_entries(id)
);
-- A bank reference can be used once (unless that claim was rejected); one open claim per franchisee.
create unique index fee_claims_utr_once on franchise.fee_claims (utr) where status <> 'rejected';
create unique index fee_claims_one_open on franchise.fee_claims (org_id) where status = 'submitted';
create index fee_claims_queue on franchise.fee_claims (claimed_at) where status = 'submitted';

alter table franchise.fee_claims enable row level security;
create policy fee_claims_visible on franchise.fee_claims for select to authenticated
  using (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a
         where a.org_id = fee_claims.org_id and a.role = 'franchisee_owner'));
grant select on franchise.fee_claims to authenticated;
grant all on franchise.fee_claims to service_role;

-- The franchisee's fee and purchase limit: confirmed fees add up; the limit is always 2 × the fee (PRD 18.1).
create or replace function franchise.fee_state(franchisee uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare paid bigint; tier franchise.fee_tiers; open_claim franchise.fee_claims;
begin
  if not (identity.is_qapda_staff() or exists (select 1 from identity.my_active_memberships() a where a.org_id = franchisee)) then
    raise exception 'Not allowed';
  end if;
  select coalesce(sum(amount_paise), 0) into paid from franchise.fee_claims where org_id = franchisee and status = 'confirmed';
  select * into tier from franchise.fee_tiers where fee_paise = paid;
  select * into open_claim from franchise.fee_claims where org_id = franchisee and status = 'submitted';
  return jsonb_build_object('fee_paid_paise', paid, 'limit_paise', paid * 2, 'tier_id', tier.id,
    'open_claim', case when open_claim.id is null then null else jsonb_build_object('id', open_claim.id, 'amount_paise', open_claim.amount_paise,
      'utr', open_claim.utr, 'paid_on', open_claim.paid_on, 'claimed_at', open_claim.claimed_at) end,
    'last_rejection', (select jsonb_build_object('note', c.note, 'decided_at', c.decided_at) from franchise.fee_claims c
                       where c.org_id = franchisee and c.status = 'rejected' order by c.decided_at desc limit 1));
end $$;

-- The franchisee owner reports a bank transfer for a tier. The amount is worked out here, never typed:
-- joining pays the tier fee; an upgrade pays only the difference (PRD 18.3).
create or replace function franchise.claim_fee_payment(franchisee uuid, tier uuid, bank_ref text, paid_date date)
returns uuid language plpgsql security definer set search_path = '' as $$
declare t franchise.fee_tiers; paid bigint; new_id uuid; ref text := upper(regexp_replace(coalesce(bank_ref, ''), '[\s-]', '', 'g'));
begin
  if not config.switch_on('franchise.fee_payment') then raise exception 'Fee payment is not open yet'; end if;
  if not identity.can_act(franchisee, array['franchisee_owner']) then
    raise exception 'Only the owner of an approved shop can pay the fee';
  end if;
  if (select kind from identity.organisations where id = franchisee) <> 'franchisee' then raise exception 'Only franchisees pay a fee'; end if;
  select * into t from franchise.fee_tiers where id = tier and retired_at is null;
  if t.id is null then raise exception 'Choose an available tier'; end if;
  if ref !~ '^[A-Z0-9]{8,22}$' then raise exception 'Enter the bank reference (UTR) exactly as on your bank statement — 8 to 22 letters and digits'; end if;
  if paid_date is null or paid_date > (now() at time zone 'Asia/Kolkata')::date or paid_date < (now() at time zone 'Asia/Kolkata')::date - 30 then
    raise exception 'Payment date must be within the last 30 days';
  end if;
  if exists (select 1 from franchise.fee_claims where org_id = franchisee and status = 'submitted') then
    raise exception 'A payment is already being checked by QAPDA';
  end if;
  if exists (select 1 from franchise.fee_claims where utr = ref and status <> 'rejected') then
    raise exception 'This bank reference has already been used';
  end if;
  select coalesce(sum(amount_paise), 0) into paid from franchise.fee_claims where org_id = franchisee and status = 'confirmed';
  if t.fee_paise <= paid then raise exception 'Choose a tier above your current fee'; end if;
  insert into franchise.fee_claims (org_id, tier_id, kind, amount_paise, utr, paid_on, claimed_by)
    values (franchisee, tier, case when paid = 0 then 'join' else 'upgrade' end, t.fee_paise - paid, ref, paid_date, auth.uid())
    returning id into new_id;
  perform identity.audit(franchisee, 'fee_claim', 'franchise.fee_claims:' || new_id, null,
    jsonb_build_object('amount_paise', t.fee_paise - paid, 'utr', ref, 'paid_on', paid_date));
  return new_id;
end $$;

-- QAPDA staff confirm after seeing the money in the bank statement: the ledger entry is posted (once).
create or replace function franchise.confirm_fee_claim(claim uuid, decision_note text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare c franchise.fee_claims; escrow uuid; held uuid; entry uuid;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can confirm payments'; end if;
  select * into c from franchise.fee_claims where id = claim for update;
  if c.id is null then raise exception 'Payment not found'; end if;
  if c.status <> 'submitted' then raise exception 'This payment was already %', c.status; end if;
  -- Accounts: QAPDA's held money, and the franchisee's fee held.
  insert into ledger.accounts (org_id, kind) values (null, 'escrow_cash') on conflict (org_id, kind) do nothing;
  insert into ledger.accounts (org_id, kind) values (c.org_id, 'franchisee_fee_held') on conflict (org_id, kind) do nothing;
  select id into escrow from ledger.accounts where org_id is null and kind = 'escrow_cash';
  select id into held from ledger.accounts where org_id = c.org_id and kind = 'franchisee_fee_held';
  -- franchiseeFeePaid (core/ledger postings.ts): debit escrow_cash, credit franchisee_fee_held, same amount.
  insert into ledger.journal_entries (kind, occurred_at, idempotency_key, note)
    values ('franchisee_fee_paid', c.paid_on::timestamptz, 'fee:' || c.id, 'Bank transfer UTR ' || c.utr)
    returning id into entry;
  insert into ledger.journal_lines (entry_id, account_id, side, paise) values
    (entry, escrow, 'debit', c.amount_paise),
    (entry, held, 'credit', c.amount_paise);
  update franchise.fee_claims set status = 'confirmed', decided_by = auth.uid(), decided_at = now(), note = decision_note,
    journal_entry_id = entry where id = claim;
  perform identity.audit(c.org_id, 'fee_confirmed', 'franchise.fee_claims:' || claim, jsonb_build_object('status', 'submitted'),
    jsonb_build_object('status', 'confirmed', 'amount_paise', c.amount_paise, 'journal_entry', entry));
  return entry;
end $$;

create or replace function franchise.reject_fee_claim(claim uuid, decision_note text)
returns void language plpgsql security definer set search_path = '' as $$
declare c franchise.fee_claims;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can reject payments'; end if;
  if coalesce(trim(decision_note), '') = '' then raise exception 'Give a reason (the shop owner sees it)'; end if;
  select * into c from franchise.fee_claims where id = claim for update;
  if c.id is null then raise exception 'Payment not found'; end if;
  if c.status <> 'submitted' then raise exception 'This payment was already %', c.status; end if;
  update franchise.fee_claims set status = 'rejected', decided_by = auth.uid(), decided_at = now(), note = decision_note where id = claim;
  perform identity.audit(c.org_id, 'fee_rejected', 'franchise.fee_claims:' || claim, jsonb_build_object('status', 'submitted'),
    jsonb_build_object('status', 'rejected', 'note', decision_note));
end $$;

revoke execute on function config.set_setting(text, jsonb), franchise.fee_state(uuid), franchise.claim_fee_payment(uuid, uuid, text, date),
  franchise.confirm_fee_claim(uuid, text), franchise.reject_fee_claim(uuid, text) from public;
grant execute on function config.set_setting(text, jsonb), franchise.fee_state(uuid), franchise.claim_fee_payment(uuid, uuid, text, date),
  franchise.confirm_fee_claim(uuid, text), franchise.reject_fee_claim(uuid, text) to authenticated, service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('franchise.fee_payment', null, false, 'Store OS: pay the franchisee fee by bank transfer; Admin: confirm payments'),
  ('store.app',             null, false, 'Store OS app for franchisees (join, KYC, fee, limit)');
