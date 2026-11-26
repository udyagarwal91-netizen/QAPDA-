-- Checks for migration 0018: the shop's own products, sold on the same bill as brand pieces.
-- Builds on checks_0017: F holds 2222222222 (received again after a return) and 4444444446; gateway = razorpay (live).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null, '{"name": "Cotton socks", "hsn": "6115", "gst_bps": 500, "price_paise": 9900}');
    raise exception 'FAIL: own products while switched off';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: own products are off until switched on';
end $$;
reset role;
update config.feature_switches set enabled = true where key = 'pos.own_products' and org_id is null;
set role authenticated;

do $$ declare socks uuid; belt uuid; begin
  begin perform catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null, '{"name": "Belt", "hsn": "42", "gst_bps": 500, "price_paise": 29900}');
    raise exception 'FAIL: bad HSN accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null, '{"name": "Belt", "hsn": "4203", "gst_bps": 700, "price_paise": 29900}');
    raise exception 'FAIL: odd GST accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null, '{"name": "Belt", "hsn": "4203", "gst_bps": 1800, "price_paise": 59900, "mrp_paise": 49900}');
    raise exception 'FAIL: price above MRP';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  socks := catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null,
    '{"name": "Cotton socks", "colour": "Black", "size": "Free", "hsn": "6115", "gst_bps": 500, "price_paise": 9900, "stock": 3}');
  belt := catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null,
    '{"name": "Leather belt", "hsn": "4203", "gst_bps": 1800, "price_paise": 49900, "mrp_paise": 59900, "code": "8901234567890"}');
  assert (select code from catalog.own_items where id = socks) ~ '^S[2-9A-HJ-NP-Z]{7}$', 'QAPDA label code made';
  assert (select stock from catalog.own_items where id = socks) = 3 and (select stock from catalog.own_items where id = belt) = 0, 'opening stock';
  begin perform catalog.save_own_item('10000000-0000-0000-0000-00000000000f', null, '{"name": "Another belt", "hsn": "4203", "gst_bps": 1800, "price_paise": 100, "code": "8901234567890"}');
    raise exception 'FAIL: code used twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform set_config('qapda.socks', socks::text, false); perform set_config('qapda.belt', belt::text, false);
  raise notice 'ok: the owner adds own products with his price, HSN, GST, code or barcode; mistakes are refused';
end $$;

-- Ring up and sell: own items by code (quantity), brand pieces by serial, one bill.
do $$ declare r jsonb; s pos.sales; sc text := (select code from catalog.own_items where id = current_setting('qapda.socks')::uuid); begin
  r := pos.ring_up('10000000-0000-0000-0000-00000000000f', '8901234567890');
  assert r ->> 'reason' like 'Leather belt is out of stock%', 'out of stock refused';
  perform catalog.adjust_own_stock('10000000-0000-0000-0000-00000000000f', current_setting('qapda.belt')::uuid, 2, 'bought from wholesaler');
  r := pos.ring_up('10000000-0000-0000-0000-00000000000f', lower(sc));
  assert r ->> 'kind' = 'own' and (r ->> 'price_paise')::bigint = 9900, 'own item rings up at the shop''s price';
  begin perform pos.create_sale('10000000-0000-0000-0000-00000000000f', array[sc, sc, sc, sc], 'cash'); raise exception 'FAIL: sold more than in stock';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  r := pos.create_sale('10000000-0000-0000-0000-00000000000f', array[sc, '2222222222', sc, '8901234567890'], 'cash');
  select * into s from pos.sales where id = (r ->> 'sale')::uuid;
  assert s.status = 'completed' and s.total_paise = 9900 * 2 + 49900 + (select mrp_paise from catalog.skus where code = 'CLN-BXT-WHT-S'), 'mixed bill total';
  assert (select count(*) from pos.sale_lines where sale_id = s.id) = 3 and (select qty from pos.sale_lines where sale_id = s.id and own_item_id = current_setting('qapda.socks')::uuid) = 2, 'socks one line of 2';
  assert (select taxable_paise + cgst_paise + sgst_paise from pos.sale_lines where sale_id = s.id and own_item_id = current_setting('qapda.belt')::uuid) = 49900, 'belt GST at 18% adds up';
  assert (select stock from catalog.own_items where id = current_setting('qapda.socks')::uuid) = 1, 'socks stock down';
  assert (select status from inventory.pieces where serial = '2222222222') = 'sold', 'brand piece sold';
  perform set_config('qapda.sale3', s.id::text, false);
  raise notice 'ok: own items and brand pieces sell on one bill; own stock goes down; never below zero';
end $$;

-- Return the socks line: stock back, credit note.
do $$ declare r jsonb; ln uuid := (select id from pos.sale_lines where sale_id = current_setting('qapda.sale3')::uuid and own_item_id = current_setting('qapda.socks')::uuid); begin
  r := pos.return_lines(current_setting('qapda.sale3')::uuid, array[ln], 'too small');
  assert (r ->> 'amount_paise')::bigint = 19800, 'refund 2 × ₹99';
  assert (select stock from catalog.own_items where id = current_setting('qapda.socks')::uuid) = 3, 'socks back in stock';
  assert (select count(*) from catalog.own_stock_moves where item_id = current_setting('qapda.socks')::uuid) = 3, 'moves: added, sold, returned';
  begin perform pos.return_lines(current_setting('qapda.sale3')::uuid, array[ln]); raise exception 'FAIL: returned twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: returning own items puts them back in stock with a credit note, once';
end $$;

-- Walls: the cashier sells and counts stock but cannot set prices; nobody else sees the shop's products.
reset role;
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000e9', '10000000-0000-0000-0000-00000000000f', 'cashier')
  on conflict do nothing;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e9', false);
do $$ begin
  begin perform catalog.save_own_item('10000000-0000-0000-0000-00000000000f', current_setting('qapda.socks')::uuid, '{"name": "Cotton socks", "hsn": "6115", "gst_bps": 500, "price_paise": 1}');
    raise exception 'FAIL: cashier changed a price';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert catalog.adjust_own_stock('10000000-0000-0000-0000-00000000000f', current_setting('qapda.socks')::uuid, 1, 'found one') = 4, 'cashier counts stock';
  raise notice 'ok: the cashier counts stock but cannot change prices';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f3', false);
do $$ begin
  assert (select count(*) from catalog.own_items) = 0, 'other shop sees none';
  assert (pos.ring_up('10000000-0000-0000-0000-0000000000f3', '8901234567890') ->> 'ok')::boolean = false, 'other shop cannot sell them';
  begin update catalog.own_items set price_paise = 1; raise exception 'FAIL: app wrote own items';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: other shops neither see nor sell these products; apps cannot write them directly';
end $$;
reset role;
