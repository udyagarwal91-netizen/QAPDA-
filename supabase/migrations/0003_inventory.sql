-- 0003 Inventory and QR: pieces, boxes and the append-only scan log. PRD Section 16.
create schema if not exists inventory;

create table inventory.boxes (
  serial        char(10) primary key,
  org_id        uuid not null references identity.organisations(id), -- brand that packed it, or franchisee for a return box
  kind          text not null check (kind in ('dispatch', 'return')),
  order_id      uuid,
  box_no        integer,
  box_count     integer,
  status        text not null default 'created' check (status in ('created', 'sealed', 'dispatched', 'received', 'opened', 'emptied', 'inspected')),
  created_at    timestamptz not null default now()
);

-- In production this table is partitioned by season (Architecture Section 10).
create table inventory.pieces (
  serial         char(10) primary key,
  org_id         uuid not null references identity.organisations(id),  -- brand that owns the piece
  sku_id         uuid references catalog.skus(id),
  holder_org_id  uuid references identity.organisations(id),           -- franchisee holding it
  box_serial     char(10) references inventory.boxes(serial),
  status         text not null default 'printed' check (status in (
                   'printed', 'packed', 'dispatched', 'received', 'sold', 'returned', 'closed', 'damaged', 'void')),
  printed_at     timestamptz not null default now(),
  received_at    timestamptz,               -- starts the 30-day return clock
  closed_at      timestamptz                -- day 30: no longer returnable, settled to the brand
);
create index pieces_holder_idx on inventory.pieces (holder_org_id, status);
create index pieces_clock_idx on inventory.pieces (received_at) where status = 'received';

create table inventory.scan_events (
  id            bigint generated always as identity primary key,
  piece_serial  char(10),
  box_serial    char(10),
  org_id        uuid not null references identity.organisations(id),   -- who scanned
  user_id       uuid,
  action        text not null check (action in (
                  'pack', 'seal', 'dispatch', 'receive', 'spot_check', 'pos_sale', 'pick', 'rider_pickup',
                  'deliver', 'customer_return', 'retailer_return', 'replace', 'audit', 'reprint')),
  result        text not null check (result in ('accepted', 'rejected')),
  reason        text,
  device_id     text,
  scanned_at    timestamptz not null,       -- when it happened on the device (offline scans sync later)
  synced_at     timestamptz not null default now(),
  check (piece_serial is not null or box_serial is not null)
);
create index scan_piece_idx on inventory.scan_events (piece_serial, scanned_at);

grant usage on schema inventory to authenticated, service_role;
