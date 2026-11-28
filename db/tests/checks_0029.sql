-- Checks for migration 0029: brand wallet (recharge, spend, refund), AI listing stand-in, WhatsApp campaigns and bot.
reset role;
update config.feature_switches set enabled = true where key in ('engage.wallet', 'engage.ai', 'engage.whatsapp') and org_id is null;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);

-- A shop cannot recharge or use a brand's wallet; a brand cannot spend what it has not recharged.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform engage.recharge('10000000-0000-0000-0000-00000000000a', 100000, 'upi'); raise exception 'FAIL: shop recharged a brand wallet';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform engage.send_campaign('10000000-0000-0000-0000-00000000000f', 'customers', 'Big sale today!'); raise exception 'FAIL: shop sent a broadcast';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: shops cannot recharge a brand wallet or send WhatsApp broadcasts';
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  begin perform engage.ai_run('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'ai_description'); raise exception 'FAIL: spent with an empty wallet';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like 'Not enough credits%', sqlerrm; end;
  begin perform engage.recharge('10000000-0000-0000-0000-00000000000a', 10000, 'upi'); raise exception 'FAIL: ₹100 recharge allowed';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform engage.ai_run('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000b', 'ai_description'); raise exception 'FAIL: AI on another brand''s product';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: an empty wallet refuses AI actions; recharge at least ₹500; only own products';
end $$;

-- Recharge ₹1,000 through the test gateway: credited only when the gateway confirms.
do $$ declare r jsonb; w jsonb; begin
  r := engage.recharge('10000000-0000-0000-0000-00000000000a', 100000, 'upi');
  assert (engage.wallet('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint = 0, 'not credited before payment';
  perform payments.test_decide((r -> 'payment' ->> 'id')::uuid, true);
  w := engage.wallet('10000000-0000-0000-0000-00000000000a');
  assert (w ->> 'balance_paise')::bigint = 100000, 'credited ₹1,000: ' || w;
  raise notice 'ok: recharge of ₹1,000 is credited when the gateway confirms';
end $$;

-- AI description (₹5) is charged; an image action (₹20) is refunded because the AI model is not connected.
do $$ declare r jsonb; begin
  r := engage.ai_run('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'ai_description');
  assert r ->> 'status' = 'done' and (r -> 'result' ->> 'description') like 'Colin Classic Trunk%', r::text;
  assert (engage.wallet('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint = 99500, 'charged ₹5';
  r := engage.ai_run('10000000-0000-0000-0000-00000000000a', '20000000-0000-0000-0000-00000000000a', 'ai_model_image');
  assert r ->> 'status' = 'failed' and (r ->> 'cost_paise')::bigint = 0, r::text;
  assert (engage.wallet('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint = 99500, 'image refunded';
  raise notice 'ok: AI description charged ₹5; a failed image generation is refunded in full';
end $$;

-- Brand B cannot see brand A's wallet or jobs.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  begin perform engage.wallet('10000000-0000-0000-0000-00000000000a'); raise exception 'FAIL: brand B saw brand A wallet';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert (select count(*) from engage.ai_jobs) = 0 and (select count(*) from engage.recharges) = 0, 'brand B sees nothing of brand A';
  raise notice 'ok: a brand sees only its own wallet, recharges and AI jobs';
end $$;

-- Campaigns: a brand pays per message; QAPDA sends free. Messages wait in the outbox for the WhatsApp provider.
reset role;
update auth.users set phone = '919000000099' where id = '00000000-0000-0000-0000-0000000000f1' and phone is null;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ declare r jsonb; begin
  r := engage.send_campaign('10000000-0000-0000-0000-00000000000a', 'shops', 'New Colin trunks are in — order a refill today.');
  assert (r ->> 'recipients')::int >= 1 and (r ->> 'cost_paise')::bigint = (r ->> 'recipients')::int * 50, r::text;
  assert (engage.wallet('10000000-0000-0000-0000-00000000000a') ->> 'balance_paise')::bigint = 99500 - (r ->> 'cost_paise')::bigint, 'charged per message';
  assert (select count(*) from engage.outbox) = 0, 'a brand does not read the outbox';
  raise notice 'ok: a brand''s campaign is charged 50p per message';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ declare r jsonb; begin
  r := engage.send_campaign(null, 'shops', 'QAPDA: the festive range is live.');
  assert (r ->> 'cost_paise')::bigint = 0, 'QAPDA sends free';
  assert (select count(*) from engage.outbox where status = 'queued') >= 2, 'messages queued';
  perform engage.set_rates('{"ai_description": 700}');
  assert (engage.rates() ->> 'ai_description')::int = 700 and (engage.rates() ->> 'whatsapp_message')::int = 50, 'rate card merged';
  begin perform engage.set_rates('{"free_lunch": 1}'); raise exception 'FAIL: unknown rate';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: QAPDA campaigns are free and queue in the outbox; QAPDA sets the rate card';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  begin perform engage.set_rates('{"ai_description": 1}'); raise exception 'FAIL: brand set rates';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only QAPDA sets the rate card';
end $$;

-- The bot asks for the location first.
do $$ begin
  assert engage.bot_reply('hi') like '%Share your location%', 'asks for location';
  raise notice 'ok: the WhatsApp bot asks for the customer''s location first';
end $$;

-- The ledger stays balanced: wallet = recharges − usage + refunds.
reset role;
do $$ begin
  assert (select coalesce(sum(case side when 'credit' then paise else -paise end), 0) from ledger.journal_lines l join ledger.accounts a on a.id = l.account_id
           where a.org_id = '10000000-0000-0000-0000-00000000000a' and a.kind = 'wallet') = ledger.balance('10000000-0000-0000-0000-00000000000a', 'wallet'), 'wallet balance';
  raise notice 'ok: wallet ledger matches';
end $$;

-- A product with no SKUs still gets a description (0030).
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  begin perform engage.ai_run('10000000-0000-0000-0000-00000000000b', '20000000-0000-0000-0000-00000000000b', 'ai_description'); raise exception 'FAIL: brand B has no credits';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; assert sqlerrm like 'Not enough credits%', sqlerrm; end;
end $$;
reset role;
do $$ begin
  insert into catalog.products (id, org_id, ownership, base_code, name, hsn, gst_bps) values ('20000000-0000-0000-0000-0000000000e1', '10000000-0000-0000-0000-00000000000b', 'brand', 'BB-EMPTY', 'Empty', '6109', 500);
  assert catalog.product_facts('20000000-0000-0000-0000-0000000000e1') -> 'colours' = '[]'::jsonb, 'empty colours are a list';
  delete from catalog.products where id = '20000000-0000-0000-0000-0000000000e1';
  raise notice 'ok: AI facts for a product with no SKUs are empty lists, not null';
end $$;

-- Anonymous visitors can ask the bot, and nothing else in engage (0031).
set role anon;
do $$ begin
  assert engage.bot_reply('hi') like '%Share your location%', 'anon bot';
  begin perform engage.rates(); raise exception 'FAIL: anon read rates';
  exception when insufficient_privilege then null; end;
  begin perform count(*) from engage.outbox; raise exception 'FAIL: anon read outbox';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: anonymous visitors can only talk to the bot';
end $$;
reset role;
