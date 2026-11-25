-- Checks for migration 0007: addressed boxes, safe re-sent scans, feature switches.

-- ---------- seed (as the database owner) ----------
insert into inventory.boxes (serial, org_id, kind, status, addressed_to) values
  ('BOXAAAAAA2', '10000000-0000-0000-0000-00000000000a', 'dispatch', 'dispatched', '10000000-0000-0000-0000-00000000000f'),
  ('BOXBBBBBB2', '10000000-0000-0000-0000-00000000000b', 'dispatch', 'dispatched', null);
insert into config.feature_switches (key, org_id, enabled) values
  ('inventory.receive_by_box', '10000000-0000-0000-0000-00000000000f', true);

do $$ begin
  insert into inventory.scan_events (box_serial, org_id, action, result, device_id, client_scan_id, scanned_at)
    values ('BOXAAAAAA2', '10000000-0000-0000-0000-00000000000f', 'receive', 'accepted', 'phone-1', 'scan-1', now());
  begin
    insert into inventory.scan_events (box_serial, org_id, action, result, device_id, client_scan_id, scanned_at)
      values ('BOXAAAAAA2', '10000000-0000-0000-0000-00000000000f', 'receive', 'accepted', 'phone-1', 'scan-1', now());
    raise exception 'FAIL: the same offline scan was stored twice';
  exception when unique_violation then
    raise notice 'ok: a re-sent offline scan is stored once';
  end;
  -- the same id from a different phone is a different scan
  insert into inventory.scan_events (box_serial, org_id, action, result, device_id, client_scan_id, scanned_at)
    values ('BOXAAAAAA2', '10000000-0000-0000-0000-00000000000f', 'spot_check', 'accepted', 'phone-2', 'scan-1', now());
  raise notice 'ok: different phones do not collide';
end $$;

-- These users passed the authenticator app (second factor), required for their roles since migration 0008.
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
set role authenticated;

-- Franchisee F: sees the box addressed to him before any piece in it is his; switch on only for him.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select count(*) from inventory.boxes) = 1, 'franchisee sees only the box addressed to him';
  assert config.switch_on('inventory.receive_by_box'), 'pilot switch on for franchisee F';
  assert not config.switch_on('inventory.return_boxing'), 'other switches stay off';
  assert not config.switch_on('no.such.switch'), 'unknown switch is off';
  begin
    update config.feature_switches set enabled = true where key = 'inventory.return_boxing';
    raise exception 'FAIL: an app turned on a feature switch';
  exception when insufficient_privilege then
    raise notice 'ok: apps cannot change feature switches';
  end;
  raise notice 'ok: franchisee F sees addressed box and his switches';
end $$;

-- Brand B: does not see brand A's box addressed to F, and the switch is off for it.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  assert (select count(*) from inventory.boxes) = 1, 'brand B sees only its own box';
  assert not config.switch_on('inventory.receive_by_box'), 'pilot switch off for brand B';
  assert (select count(*) from config.feature_switches where org_id is not null) = 0, 'brand B cannot see F''s switch row';
  raise notice 'ok: brand B isolated from addressed boxes and other orgs'' switches';
end $$;

-- Nobody logged in.
select set_config('request.jwt.claim.sub', '', false);
do $$ begin
  assert (select count(*) from inventory.boxes) = 0, 'no login, no boxes';
  assert not config.switch_on('inventory.receive_by_box'), 'no login, switch off';
  raise notice 'ok: anonymous sees no boxes';
end $$;
reset role;
