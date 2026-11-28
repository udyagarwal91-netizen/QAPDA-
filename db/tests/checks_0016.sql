-- Checks for migration 0016: receive by box. Builds on checks_0015: box 888888888E (4 pieces of brand A) is dispatched
-- to franchisee F as the only box of sub-order 9…02.
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000f3', '919000000041');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-0000000000f3', 'franchisee', 'Shop G', 'approved');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000f3', '10000000-0000-0000-0000-0000000000f3', 'franchisee_owner');

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  begin perform orders.box_for_receiving('10000000-0000-0000-0000-0000000000f3', '888888888E'); raise exception 'FAIL: received while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: receiving is off until its switch is on';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'inventory.receive_by_box' and org_id is null;
set role authenticated;

-- Another shop scans F's box: refused, logged, raised to QAPDA and the brand. It sees nothing inside.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ declare r jsonb; begin
  r := orders.box_for_receiving('10000000-0000-0000-0000-0000000000f3', '888888888E');
  assert not (r ->> 'ok')::boolean and r ->> 'reason' like '%another shop%', 'wrong shop refused';
  assert r -> 'pieces' is null, 'wrong shop sees no contents';
  r := orders.box_for_receiving('10000000-0000-0000-0000-0000000000f3', '888888888E');  -- scanned again: raised once
  begin perform orders.receive_box('10000000-0000-0000-0000-0000000000f3', '888888888E'); raise exception 'FAIL: wrong shop received';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from inventory.pieces where box_serial = '888888888E') = 0, 'wrong shop sees no pieces';
  r := orders.box_for_receiving('10000000-0000-0000-0000-0000000000f3', '2222222222');
  assert r ->> 'reason' = 'This box is not on any of your orders', 'unknown box refused';
  raise notice 'ok: a box scanned at the wrong shop is refused and raised; unknown boxes are refused';
end $$;
-- A brand user is not the shop.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  begin perform orders.receive_box('10000000-0000-0000-0000-00000000000f', '888888888E'); raise exception 'FAIL: brand received';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from orders.discrepancies where kind = 'wrong_shop') = 1, 'brand sees the wrong-shop alert (raised once)';
  raise notice 'ok: only the shop can receive; the brand sees the wrong-shop alert';
end $$;

-- F looks at the box, then receives it with one piece missing.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare r jsonb; begin
  r := orders.box_for_receiving('10000000-0000-0000-0000-00000000000f', '888888888e');
  assert (r ->> 'ok')::boolean and jsonb_array_length(r -> 'pieces') = 4 and (r ->> 'box_no')::int = 1, 'shop sees the 4 pieces';
  assert r ->> 'brand' = 'Brand A' and r -> 'pieces' -> 0 -> 'sku' ->> 'product' is not null, 'brand and product names shown';
  begin perform orders.receive_box('10000000-0000-0000-0000-00000000000f', '888888888E', array['777777777U']); raise exception 'FAIL: missing piece not in box accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := orders.receive_box('10000000-0000-0000-0000-00000000000f', '888888888E', array['666666666A']);
  assert jsonb_array_length(r -> 'received') = 3 and jsonb_array_length(r -> 'missing') = 1 and (r ->> 'boxes_left')::int = 0, 'three received, one missing';
  assert (select count(*) from inventory.pieces where box_serial = '888888888E' and status = 'received'
          and holder_org_id = '10000000-0000-0000-0000-00000000000f' and received_at is not null) = 3, 'pieces are the shop''s, clock started';
  assert (select count(*) from inventory.pieces where serial = '666666666A') = 0, 'missing piece is not the shop''s';
  assert (select status from orders.sub_orders where id = '90000000-0000-0000-0000-000000000002') = 'received', 'part received';
  assert (select count(*) from orders.discrepancies where kind = 'missing_pieces' and pieces = array['666666666A']) = 1, 'missing piece raised';
  r := orders.box_for_receiving('10000000-0000-0000-0000-00000000000f', '888888888E');
  assert r ->> 'reason' = 'This box was already received', 'second scan refused';
  begin perform orders.receive_box('10000000-0000-0000-0000-00000000000f', '888888888E'); raise exception 'FAIL: received twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform orders.report_boxes_not_received('10000000-0000-0000-0000-00000000000f', '90000000-0000-0000-0000-000000000002'); raise exception 'FAIL: reported after receiving';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select bool_and(received) from orders.my_boxes('10000000-0000-0000-0000-00000000000f')), 'my boxes shows received';
  raise notice 'ok: one scan receives the box; the missing piece is not received and is raised; no second receipt';
end $$;
-- Brand B sees none of this; shop G sees only its own wrong-shop report.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  assert (select count(*) from orders.discrepancies) = 0, 'brand B sees no problems';
  raise notice 'ok: other brands see no receiving problems';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  assert (select count(*) from orders.discrepancies) = 1, 'shop G sees only its own report';
  assert (select count(*) from orders.my_boxes('10000000-0000-0000-0000-00000000000f')) = 0, 'shop G cannot list F''s boxes';
  raise notice 'ok: another shop sees only its own report and none of F''s boxes';
end $$;
reset role;
do $$ begin
  assert (select status from inventory.pieces where serial = '666666666A') = 'dispatched', 'missing piece stays on the way';
  assert (select count(*) from inventory.scan_events where box_serial = '888888888E' and action = 'receive' and result = 'accepted') = 1, 'one receipt logged';
  assert (select count(*) from inventory.scan_events where box_serial = '888888888E' and action = 'receive' and result = 'rejected'
          and org_id = '10000000-0000-0000-0000-0000000000f3') = 2, 'both wrong-shop scans logged';
  assert (select count(*) from audit.events where action in ('box_received', 'box_wrong_shop')) = 2, 'receiving is in the audit log';
  begin
    set local role authenticated;
    insert into orders.discrepancies (kind, sub_order_id, org_id, franchisee_id, reported_by_org)
      values ('missing_pieces', '90000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-00000000000a', '10000000-0000-0000-0000-00000000000f', '10000000-0000-0000-0000-00000000000f');
    raise exception 'FAIL: app wrote a discrepancy directly';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: every receiving scan and refusal is logged; problems are raised only through the functions';
end $$;
