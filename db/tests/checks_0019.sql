-- Checks for migration 0019: shop stock and the stock audit. Builds on checks_0018: F holds 4444444446 (received);
-- two more pieces are given to F here, one received 26 days ago.
insert into inventory.pieces (serial, org_id, sku_id, holder_org_id, status, received_at) values
  ('AUDITTEST1', '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-S'), '10000000-0000-0000-0000-00000000000f', 'received', now() - interval '26 days'),
  ('AUDITTEST2', '10000000-0000-0000-0000-00000000000a', (select id from catalog.skus where code = 'CLN-BXT-WHT-S'), '10000000-0000-0000-0000-00000000000f', 'received', now() - interval '2 days');
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform inventory.shop_stock('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: stock while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform inventory.start_audit('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: audit while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: stock screen and stock count are off until switched on';
end $$;
reset role;
update config.feature_switches set enabled = true where key in ('inventory.stock_view', 'inventory.stock_audit') and org_id is null;
set role authenticated;

do $$ declare s jsonb := inventory.shop_stock('10000000-0000-0000-0000-00000000000f'); begin
  assert jsonb_array_length(s) = 4, 'four pieces on the shelf (one from checks_0007)';
  assert s -> 0 ->> 'serial' = 'AUDITTEST1' and s -> 0 ->> 'brand' = 'Brand A' and s -> 0 -> 'sku' ->> 'product' is not null, 'oldest first, with brand and product';
  raise notice 'ok: the shop sees its brand pieces, oldest first, with brand, product and receipt date';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  begin perform inventory.shop_stock('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: other shop saw F''s stock';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform inventory.start_audit('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: other shop counted F''s stock';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: another shop can neither see nor count F''s stock';
end $$;

-- Count: scans checked; pieces not counted are treated as sold when the owner finishes.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare a uuid; r jsonb; begin
  a := inventory.start_audit('10000000-0000-0000-0000-00000000000f');
  assert inventory.start_audit('10000000-0000-0000-0000-00000000000f') = a, 'one open count at a time';
  r := inventory.audit_scan(a, '44444 44446');
  assert (r ->> 'ok')::boolean and (r ->> 'found')::int = 1 and (r ->> 'in_stock')::int = 4, 'piece counted';
  assert inventory.audit_scan(a, '4444444446') ->> 'reason' = 'Already counted', 'counted once';
  assert inventory.audit_scan(a, '2222222222') ->> 'reason' like 'This piece is sold%', 'sold piece flagged';
  assert inventory.audit_scan(a, 'ZZZZZZZZZZ') ->> 'reason' = 'This code is not a QAPDA piece', 'unknown code';
  assert inventory.audit_scan(a, '666666666A') ->> 'reason' like 'This piece belongs to another shop or brand%', 'piece not held by F flagged';
  perform inventory.audit_scan(a, 'AUDITTEST1');
  perform inventory.audit_scan(a, 'AAAAAAAAA2');
  assert jsonb_array_length(inventory.audit_missing(a)) = 1 and inventory.audit_missing(a) -> 0 ->> 'serial' = 'AUDITTEST2', 'one not counted';
  perform set_config('qapda.audit', a::text, false);
  raise notice 'ok: each piece counts once; sold, foreign and unknown pieces are flagged; the missing list is shown before finishing';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e9', false);
do $$ begin
  begin perform inventory.finish_audit(current_setting('qapda.audit')::uuid); raise exception 'FAIL: cashier finished the count';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: the cashier counts, but only the owner finishes';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; a uuid; begin
  r := inventory.finish_audit(current_setting('qapda.audit')::uuid);
  assert (r ->> 'in_stock')::int = 4 and (r ->> 'found')::int = 3 and r -> 'missing' = '["AUDITTEST2"]'::jsonb, 'result';
  assert (select status from inventory.pieces where serial = 'AUDITTEST2') = 'sold', 'missing piece treated as sold';
  assert jsonb_array_length(inventory.shop_stock('10000000-0000-0000-0000-00000000000f')) = 3, 'stock now 3';
  begin perform inventory.audit_scan(current_setting('qapda.audit')::uuid, 'AUDITTEST1'); raise exception 'FAIL: scanned into a finished count';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  a := inventory.start_audit('10000000-0000-0000-0000-00000000000f');
  assert a <> current_setting('qapda.audit')::uuid, 'a new count starts fresh';
  perform inventory.abandon_audit(a);
  assert (select status from inventory.audits where id = a) = 'abandoned', 'stopped without changes';
  raise notice 'ok: finishing treats pieces not counted as sold; a stopped count changes nothing';
end $$;
reset role;
do $$ begin
  assert (select count(*) from ledger.journal_entries where kind like '%audit%') = 0, 'no money';
  assert (select count(*) from inventory.scan_events where action = 'audit' and result = 'accepted' and piece_serial = 'AUDITTEST2') = 1, 'logged';
  assert (select count(*) from audit.events where action in ('stock_audit_started', 'stock_audit_finished', 'foreign_piece_at_audit')) >= 3, 'in the audit log';
  raise notice 'ok: a stock count posts no money; every result is logged';
end $$;
