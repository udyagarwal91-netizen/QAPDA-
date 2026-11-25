-- 0007 B2B inventory slice: boxes know who they are going to, phones can re-send offline scans
-- safely, and new features have switches. Additive only (CLAUDE.md rule 6).

-- Box → the franchisee it is addressed to (dispatch) or the brand (return). Lets the receiver see the
-- box before any piece in it is his, and lets receive-by-box refuse a box meant for someone else.
alter table inventory.boxes add column addressed_to uuid references identity.organisations(id);
create index boxes_addressed_idx on inventory.boxes (addressed_to, status);

create policy boxes_addressed on inventory.boxes for select to authenticated
  using (addressed_to = any (identity.my_org_ids()));

-- Offline scans: each scan carries the id the phone gave it. A batch sent twice is stored once.
alter table inventory.scan_events add column client_scan_id text;
create unique index scan_client_once on inventory.scan_events (device_id, client_scan_id)
  where client_scan_id is not null;

-- Feature switches (CLAUDE.md rule 7). One row with org_id null is the switch for everyone;
-- a row for an organisation overrides it for that organisation (e.g. pilot franchisees).
create schema if not exists config;

create table config.feature_switches (
  key         text not null,
  org_id      uuid references identity.organisations(id),
  enabled     boolean not null default false,
  note        text,
  updated_at  timestamptz not null default now(),
  unique nulls not distinct (key, org_id)
);

alter table config.feature_switches enable row level security;
create policy switches_visible on config.feature_switches for select to authenticated
  using (org_id is null or org_id = any (identity.my_org_ids()) or identity.is_qapda_staff());

-- Is this switch on for the logged-in user? An organisation's own row wins over the global row.
create or replace function config.switch_on(switch_key text) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(
    (select bool_or(s.enabled) from config.feature_switches s
      where s.key = switch_key and s.org_id = any (identity.my_org_ids())),
    (select s.enabled from config.feature_switches s where s.key = switch_key and s.org_id is null),
    false)
$$;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('inventory.qr_stickers',        null, false, 'Brand Panel: print piece stickers'),
  ('inventory.box_labels',         null, false, 'Brand Panel: print box labels'),
  ('inventory.offline_scan_queue', null, false, 'Store OS / packing: save scans offline and sync later'),
  ('inventory.receive_by_box',     null, false, 'Store OS: receive a whole box with one scan'),
  ('inventory.return_boxing',      null, false, 'Store OS: pack returns into a return box');

grant usage on schema config to authenticated, service_role;
grant select on config.feature_switches to authenticated;
grant all on config.feature_switches to service_role;
grant execute on function config.switch_on(text) to authenticated;
