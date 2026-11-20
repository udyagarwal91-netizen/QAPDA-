-- 0004 Ledger: append-only double-entry money record. PRD Section 20, Architecture Section 7.
-- The database itself refuses unbalanced entries and any edit or delete.
create schema if not exists ledger;

create table ledger.accounts (
  id       uuid primary key default gen_random_uuid(),
  org_id   uuid references identity.organisations(id),   -- null = QAPDA's own account
  kind     text not null,
  unique nulls not distinct (org_id, kind)
);

create table ledger.journal_entries (
  id               uuid primary key default gen_random_uuid(),
  kind             text not null,
  occurred_at      timestamptz not null,
  idempotency_key  text not null unique,      -- a retried webhook or job can never post twice
  order_id         uuid,
  piece_serial     char(10),
  note             text,
  posted_at        timestamptz not null default now()
);

create table ledger.journal_lines (
  id        bigint generated always as identity primary key,
  entry_id  uuid not null references ledger.journal_entries(id),
  account_id uuid not null references ledger.accounts(id),
  side      text not null check (side in ('debit', 'credit')),
  paise     bigint not null check (paise > 0)
);
create index lines_account_idx on ledger.journal_lines (account_id);
create index lines_entry_idx on ledger.journal_lines (entry_id);

-- Append-only: no updates or deletes, ever. Corrections are reversing entries.
create or replace function ledger.refuse_change() returns trigger language plpgsql as $$
begin
  raise exception 'ledger is append-only: % on % is not allowed; post a reversing entry instead', tg_op, tg_table_name;
end $$;

create trigger entries_no_change before update or delete on ledger.journal_entries
  for each row execute function ledger.refuse_change();
create trigger lines_no_change before update or delete on ledger.journal_lines
  for each row execute function ledger.refuse_change();

-- Every entry must balance, checked at commit so all its lines can be inserted first.
create or replace function ledger.check_balanced() returns trigger language plpgsql as $$
declare dr bigint; cr bigint; n int;
begin
  select coalesce(sum(paise) filter (where side = 'debit'), 0),
         coalesce(sum(paise) filter (where side = 'credit'), 0), count(*)
    into dr, cr, n
    from ledger.journal_lines where entry_id = new.entry_id;
  if n < 2 or dr <> cr then
    raise exception 'unbalanced journal entry %: debits % credits % lines %', new.entry_id, dr, cr, n;
  end if;
  return null;
end $$;

create constraint trigger lines_balanced after insert on ledger.journal_lines
  deferrable initially deferred for each row execute function ledger.check_balanced();

-- What QAPDA owes each account holder (credit minus debit).
create view ledger.account_balances with (security_invoker = true) as
  select a.id as account_id, a.org_id, a.kind,
         coalesce(sum(case when l.side = 'credit' then l.paise else -l.paise end), 0) as balance_paise
  from ledger.accounts a left join ledger.journal_lines l on l.account_id = a.id
  group by a.id, a.org_id, a.kind;

grant usage on schema ledger to authenticated, service_role;
