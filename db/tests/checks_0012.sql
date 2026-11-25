-- Checks for migration 0012: categories, save_product, box availability (same example as core/catalog
-- listing.test.ts), publish rules. Users: a1 brand A owner, a3 brand A packing, b1 brand B owner, c1 QAPDA admin.

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);

-- Save a product: White S10 M20 L5 (MRP ₹300), Black S4 M8 L0 (MRP ₹320), rate ₹120, seven boxes.
do $$ declare pid uuid; begin
  pid := catalog.save_product($j${
    "org_id": "10000000-0000-0000-0000-00000000000a", "name": "Colin Box Test", "base_code": "cln-bxt", "category": "Innerwear",
    "hsn": "6107", "gst_bps": 500, "has_colours": true, "sizes": ["S","M","L"], "try_and_buy": true,
    "colours": [{"name":"White","hex":"#fff","code":"WHT"},{"name":"Black","hex":"#000","code":"BLK"}],
    "competitor_refs": [{"brand":"Jockey","mrp_paise":39900}],
    "skus": [
      {"code":"CLN-BXT-WHT-S","colour":"White","size":"S","mrp_paise":30000,"brand_rate_paise":12000,"stock":10},
      {"code":"CLN-BXT-WHT-M","colour":"White","size":"M","mrp_paise":30000,"brand_rate_paise":12000,"stock":20},
      {"code":"CLN-BXT-WHT-L","colour":"White","size":"L","mrp_paise":30000,"brand_rate_paise":12000,"stock":5},
      {"code":"CLN-BXT-BLK-S","colour":"Black","size":"S","mrp_paise":32000,"brand_rate_paise":12000,"stock":4},
      {"code":"CLN-BXT-BLK-M","colour":"Black","size":"M","mrp_paise":32000,"brand_rate_paise":12000,"stock":8},
      {"code":"CLN-BXT-BLK-L","colour":"Black","size":"L","mrp_paise":32000,"brand_rate_paise":12000,"stock":0}],
    "units": [
      {"code":"CLN-BXT-AP","colour_rule":"brand_locks_set","size_rule":"brand_locks_ratio","pieces_per_box":8,"rule_detail":{"locked_colours":["White","Black"],"ratio":{"S":1,"M":2,"L":1}}},
      {"code":"CLN-BXT-SP","colour_rule":"buyer_picks_one","size_rule":"brand_locks_ratio","pieces_per_box":4,"rule_detail":{"ratio":{"S":1,"M":2,"L":1}}},
      {"code":"CLN-BXT-BP","colour_rule":"buyer_picks_several","size_rule":"brand_locks_ratio","pieces_per_box":4,"rule_detail":{"min_colours":2,"ratio":{"S":1,"M":1}}},
      {"code":"CLN-BXT-SO","colour_rule":"buyer_picks_one","size_rule":"buyer_splits_total","pieces_per_box":6,"rule_detail":{"per_colour":6}},
      {"code":"CLN-BXT-AL","colour_rule":"brand_locks_set","size_rule":"any_size_moq","pieces_per_box":12,"rule_detail":{"locked_colours":["White"],"moq":12}},
      {"code":"CLN-BXT-BL","colour_rule":"buyer_picks_several","size_rule":"any_size_moq","pieces_per_box":10,"rule_detail":{"min_colours":2,"moq":10}},
      {"code":"CLN-BXT-SS","colour_rule":"none","size_rule":"brand_locks_ratio","pieces_per_box":2,"rule_detail":{"ratio":{"S":1,"M":1}}}]
  }$j$::jsonb);
  perform set_config('qapda.p12', pid::text, false);
  assert (select status from catalog.products where id = pid) = 'draft', 'saved as draft';
  assert (select count(*) from catalog.skus where product_id = pid and mrp_status = 'pending') = 6, 'all MRPs wait for QAPDA';
  assert (select base_code from catalog.products where id = pid) = 'CLN-BXT', 'codes upper-cased';
  assert (select not returnable and not try_and_buy from catalog.products where id = pid), 'innerwear: non-returnable, no Try and Buy (PRD 13.2)';
  raise notice 'ok: product saved as draft; MRPs pending; innerwear made non-returnable';
end $$;

do $$ declare pid uuid := current_setting('qapda.p12')::uuid;
  got text; begin
  select string_agg(code || '=' || catalog.unit_boxes_available(id), ' ' order by code) into got from catalog.selling_units where product_id = pid;
  assert got = 'CLN-BXT-AL=2 CLN-BXT-AP=0 CLN-BXT-BL=4 CLN-BXT-BP=7 CLN-BXT-SO=7 CLN-BXT-SP=5 CLN-BXT-SS=14', 'boxes match core/catalog: ' || got;
  raise notice 'ok: boxes available match the screen calculation exactly (AP 0, SP 5, BP 7, SO 7, AL 2, BL 4, SS 14)';
end $$;

-- Rules on save.
do $$ declare pid uuid := current_setting('qapda.p12')::uuid; begin
  begin
    perform catalog.save_product(jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'name', 'Bad', 'base_code', 'BAD',
      'skus', '[{"code":"BAD-M","size":"M","mrp_paise":20000,"brand_rate_paise":10001,"stock":1}]'::jsonb));
    raise exception 'FAIL: rate above 50%% saved';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform catalog.save_product(jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'name', 'Dup', 'base_code', 'DUP',
      'skus', '[{"code":"CLN-BXT-WHT-S","size":"S","mrp_paise":20000,"brand_rate_paise":10000,"stock":1}]'::jsonb));
    raise exception 'FAIL: SKU code reused across products';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform catalog.save_product(jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'name', 'Twice', 'base_code', 'TW',
      'skus', '[{"code":"TW-M","size":"M","mrp_paise":20000,"brand_rate_paise":10000},{"code":"tw-m","size":"M","mrp_paise":20000,"brand_rate_paise":10000}]'::jsonb));
    raise exception 'FAIL: duplicate code in one product';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform catalog.save_product(jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000b', 'name', 'Into B', 'base_code', 'INB'));
    raise exception 'FAIL: brand A saved into brand B';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform catalog.save_product(jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'name', 'Shoe', 'base_code', 'SH', 'category', 'Shoes'));
    raise exception 'FAIL: unknown category';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    update catalog.selling_units set discount_bps = 500 where product_id = pid;
    raise exception 'FAIL: pack discount set';
  exception when check_violation or insufficient_privilege then null; end;
  raise notice 'ok: save refuses rate > 50%%, reused or duplicate codes, other brands, unknown categories; no pack discount';
end $$;

-- Publish: blocked until QAPDA approves MRPs, an image exists and every box can be filled.
do $$ declare pid uuid := current_setting('qapda.p12')::uuid; b text[]; begin
  b := catalog.publish_blockers(pid);
  assert 'Some MRPs are waiting for QAPDA approval' = any (b), 'MRP pending blocks';
  assert 'Add at least one image' = any (b), 'no image blocks';
  assert 'Selling unit CLN-BXT-AP: stock cannot fill one box' = any (b), 'empty box blocks';
  begin perform catalog.set_product_live(pid, true); raise exception 'FAIL: went live with blockers';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: publishing is blocked with plain reasons';
end $$;
reset role;
update catalog.skus set mrp_status = 'approved' where product_id = current_setting('qapda.p12')::uuid;
set role authenticated;
-- Brand adds an image, removes the empty AP box (replace mode), keeps the rest; then goes live.
do $$ declare pid uuid := current_setting('qapda.p12')::uuid; prod jsonb; begin
  select jsonb_build_object('id', p.id, 'org_id', p.org_id, 'name', p.name, 'base_code', p.base_code, 'category', p.category, 'hsn', p.hsn,
    'gst_bps', p.gst_bps, 'has_colours', p.has_colours, 'sizes', to_jsonb(p.sizes), 'colours', p.colours,
    'skus', (select jsonb_agg(jsonb_build_object('code', k.code, 'colour', k.colour, 'size', k.size, 'mrp_paise', k.mrp_paise,
             'brand_rate_paise', k.brand_rate_paise, 'stock', k.stock)) from catalog.skus k where k.product_id = p.id),
    'units', (select jsonb_agg(jsonb_build_object('id', u.id, 'code', u.code, 'colour_rule', u.colour_rule, 'size_rule', u.size_rule,
             'pieces_per_box', u.pieces_per_box, 'rule_detail', u.rule_detail)) from catalog.selling_units u where u.product_id = p.id and u.code <> 'CLN-BXT-AP'),
    'images', jsonb_build_array(jsonb_build_object('path', p.org_id || '/x/front.jpg', 'colour_tag', 'All'),
                                jsonb_build_object('path', '10000000-0000-0000-0000-00000000000b/stolen.jpg')))
  into prod from catalog.products p where p.id = pid;
  perform catalog.save_product(prod);
  assert (select count(*) from catalog.selling_units where product_id = pid) = 6, 'empty box removed';
  assert (select count(*) from catalog.images where product_id = pid) = 1, 'image from another brand''s folder ignored';
  assert (select count(*) from catalog.skus where product_id = pid and mrp_status = 'approved') = 6, 'unchanged MRPs keep their approval';
  perform catalog.set_product_live(pid, true);
  assert (select status from catalog.products where id = pid) = 'live', 'live';
  raise notice 'ok: with approved MRPs, an image and fillable boxes the product goes live';
end $$;

-- Changing one MRP sends it back for approval and the product back to draft.
do $$ declare pid uuid := current_setting('qapda.p12')::uuid; prod jsonb; begin
  select jsonb_build_object('id', p.id, 'org_id', p.org_id, 'name', p.name, 'base_code', p.base_code, 'category', p.category, 'hsn', p.hsn, 'gst_bps', p.gst_bps,
    'skus', (select jsonb_agg(jsonb_build_object('code', k.code, 'colour', k.colour, 'size', k.size,
             'mrp_paise', case when k.code = 'CLN-BXT-WHT-M' then 33000 else k.mrp_paise end, 'brand_rate_paise', k.brand_rate_paise, 'stock', k.stock))
             from catalog.skus k where k.product_id = p.id))
  into prod from catalog.products p where p.id = pid;
  perform catalog.save_product(prod, 'merge');
  assert (select mrp_status from catalog.skus where code = 'CLN-BXT-WHT-M') = 'pending', 'changed MRP pending again';
  assert (select count(*) from catalog.skus where product_id = pid and mrp_status = 'approved') = 5, 'others keep approval';
  assert (select status from catalog.products where id = pid) = 'draft', 'back to draft until approved';
  assert (select count(*) from catalog.selling_units where product_id = pid) = 6, 'merge mode keeps boxes not sent';
  raise notice 'ok: a changed MRP goes back to QAPDA and the product leaves the catalogue until approved';
end $$;

-- Packing role cannot list products; brand B cannot see brand A's product.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a3', false);
do $$ begin
  begin
    perform catalog.save_product(jsonb_build_object('org_id', '10000000-0000-0000-0000-00000000000a', 'name', 'Packer', 'base_code', 'PK'));
    raise exception 'FAIL: packing user listed a product';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: packing cannot list products';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  assert (select count(*) from catalog.products where base_code = 'CLN-BXT') = 0, 'brand B cannot see it';
  assert (select count(*) from catalog.images) = 0, 'brand B cannot see brand A images';
  assert catalog.publish_blockers(current_setting('qapda.p12')::uuid) = array['Product not found'], 'brand B learns nothing';
  assert (select count(*) from catalog.categories) = 7, 'categories visible to everyone';
  raise notice 'ok: other brands cannot see the product, its images or its blockers';
end $$;
reset role;
