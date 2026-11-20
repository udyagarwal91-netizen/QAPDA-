-- 0005 Audit: append-only record of every change by a user or the AI assistant. PRD Section 23.
create schema if not exists audit;

create table audit.events (
  id          bigint generated always as identity primary key,
  org_id      uuid references identity.organisations(id),
  user_id     uuid,
  via         text not null check (via in ('app', 'assistant', 'job', 'admin')),
  action      text not null,
  target      text not null,          -- e.g. 'catalog.skus:<id>'
  before      jsonb,
  after       jsonb,
  at          timestamptz not null default now()
);

create trigger audit_no_change before update or delete on audit.events
  for each row execute function ledger.refuse_change();

grant usage on schema audit to authenticated, service_role;
