-- 0029 Brand wallet, AI listing and WhatsApp campaigns / bot — with test stand-ins (PRD 14.4, 7, 17.4; decision 0024).
-- Additive. MONEY CODE: `wallet_recharge` (gateway) and `wallet_usage` (credits spent; refunded by a reversal when an action
-- fails) (core/ledger postings.ts). Separate fresh review before merge (CLAUDE.md rule 8).
-- Stand-ins: AI actions run a built-in writer until the AI model is connected (core/ai-gateway); WhatsApp messages go to an
-- outbox that the WhatsApp provider (BSP) will send from once connected; the bot answers through b2c data.

-- ---------------------------------------------------------------------------------------------------------
create schema if not exists engage;
grant usage on schema engage to authenticated, service_role;

-- Rate card (paise per action), set by QAPDA (PRD 14.4).
create or replace function engage.rates() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select value from config.settings where key = 'credit_rates'),
    '{"ai_description": 500, "ai_attributes": 300, "ai_model_image": 2000, "ai_background": 1000, "whatsapp_message": 50, "low_balance_paise": 20000}'::jsonb)
$$;

-- Wallet balance (what the brand has prepaid and not used).
create or replace function engage.wallet(org uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or identity.can_act(org, array['brand_owner', 'accounts', 'catalog_manager'])) then raise exception 'Not allowed'; end if;
  return jsonb_build_object('balance_paise', ledger.balance(org, 'wallet'), 'rates', engage.rates(),
    'low', ledger.balance(org, 'wallet') < (engage.rates() ->> 'low_balance_paise')::bigint);
end $$;

-- Recharge through the gateway (purpose 'wallet'); credited when the gateway confirms.
alter table payments.payments drop constraint payments_purpose_check;
alter table payments.payments add constraint payments_purpose_check check (purpose in ('pos_sale', 'refill', 'due', 'b2c_order', 'wallet'));

create table engage.recharges (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references identity.organisations(id),
  amount_paise bigint not null check (amount_paise >= 50000),
  payment_id  uuid,
  status      text not null default 'awaiting_payment' check (status in ('awaiting_payment', 'paid', 'cancelled')),
  created_by  uuid, created_at timestamptz not null default now(), paid_at timestamptz
);
alter table engage.recharges enable row level security;
create policy recharges_visible on engage.recharges for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on engage.recharges to authenticated;

create or replace function engage.recharge(org uuid, amount bigint, pay_method text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare r uuid; p jsonb;
begin
  if not config.switch_on('engage.wallet') then raise exception 'The wallet is not open yet'; end if;
  if not identity.can_act(org, array['brand_owner', 'accounts']) then raise exception 'Only the brand owner or accounts can recharge'; end if;
  if amount is null or amount < 50000 then raise exception 'Recharge at least ₹500'; end if;
  if pay_method not in ('upi', 'card') then raise exception 'Choose UPI or card'; end if;
  insert into engage.recharges (org_id, amount_paise, created_by) values (org, amount, auth.uid()) returning id into r;
  p := payments.start(org, 'wallet', r, amount, pay_method);
  update engage.recharges set payment_id = (p ->> 'id')::uuid where id = r;
  return jsonb_build_object('recharge', r, 'payment', p);
end $$;

create or replace function engage.recharge_paid(rch uuid, payment uuid, amount bigint) returns void
language plpgsql security definer set search_path = '' as $$
declare x engage.recharges;
begin
  select * into x from engage.recharges where id = rch for update;
  if x.id is null or x.payment_id is distinct from payment or amount <> x.amount_paise then raise exception 'Recharge not found for this payment'; end if;
  perform ledger.post_entry('wallet_recharge', 'wallet:' || rch, now(), null, 'Wallet recharge', jsonb_build_array(   -- core/ledger walletRecharge
    jsonb_build_object('org_id', null, 'account', 'escrow_cash', 'side', 'debit', 'paise', amount),
    jsonb_build_object('org_id', x.org_id, 'account', 'wallet', 'side', 'credit', 'paise', amount)));
  update engage.recharges set status = 'paid', paid_at = now() where id = rch and status = 'awaiting_payment';
end $$;

-- Spend credits (internal): refuse if the balance is short. kind: ai | whatsapp (core/ledger walletUsage).
create or replace function engage.spend(org uuid, amount bigint, product text, key text, what text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if amount <= 0 then return; end if;
  if ledger.balance(org, 'wallet') < amount then
    raise exception 'Not enough credits: this costs %, your wallet has % — recharge first', '₹' || to_char(amount / 100.0, 'FM99,99,990.00'),
      '₹' || to_char(ledger.balance(org, 'wallet') / 100.0, 'FM99,99,990.00');
  end if;
  perform ledger.post_entry('wallet_usage', key, now(), null, what, jsonb_build_array(
    jsonb_build_object('org_id', org, 'account', 'wallet', 'side', 'debit', 'paise', amount),
    jsonb_build_object('org_id', null, 'account', case product when 'ai' then 'qapda_ai_credits' when 'whatsapp' then 'qapda_whatsapp_credits' else 'qapda_ads' end, 'side', 'credit', 'paise', amount)));
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- AI listing (PRD 15.4) — the request is recorded and charged; the built-in writer stands in for the AI model.
create table engage.ai_jobs (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references identity.organisations(id),
  product_id  uuid not null,
  action      text not null check (action in ('ai_description', 'ai_attributes', 'ai_model_image', 'ai_background')),
  cost_paise  bigint not null,
  status      text not null check (status in ('done', 'failed')),
  result      jsonb,
  engine      text not null default 'stand-in',
  created_by  uuid, created_at timestamptz not null default now()
);
alter table engage.ai_jobs enable row level security;
create policy ai_jobs_visible on engage.ai_jobs for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
grant select on engage.ai_jobs to authenticated;

-- Catalog: what the writer needs about a product.
create or replace function catalog.product_facts(product uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'org_id', p.org_id, 'name', p.name, 'category', p.category, 'brand', o.name,
    'colours', (select jsonb_agg(distinct k.colour) from catalog.skus k where k.product_id = p.id and k.colour is not null),
    'sizes', (select jsonb_agg(distinct k.size) from catalog.skus k where k.product_id = p.id),
    'description', p.description)
    from catalog.products p join identity.organisations o on o.id = p.org_id where p.id = product
$$;

create or replace function engage.ai_run(org uuid, product uuid, action text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare f jsonb := catalog.product_facts(product); cost bigint := (engage.rates() ->> action)::bigint; job uuid := gen_random_uuid(); res jsonb; ok boolean := true;
begin
  if not config.switch_on('engage.ai') then raise exception 'AI listing is not open yet'; end if;
  if not identity.can_act(org, array['brand_owner', 'catalog_manager']) then raise exception 'Only the brand''s catalogue team can use AI listing'; end if;
  if f is null or (f ->> 'org_id')::uuid <> org then raise exception 'Product not found'; end if;
  if cost is null then raise exception 'Unknown AI action'; end if;
  perform engage.spend(org, cost, 'ai', 'ai:' || job, 'AI ' || action);
  if action = 'ai_description' then
    res := jsonb_build_object('title', (f ->> 'brand') || ' ' || (f ->> 'name'),
      'description', (f ->> 'name') || ' by ' || (f ->> 'brand') || coalesce(' — ' || lower(f ->> 'category'), '') ||
        '. Comfortable everyday fit, made for all-day wear.' ||
        coalesce(' Available in ' || (select string_agg(x, ', ') from jsonb_array_elements_text(f -> 'colours') x) || '.', '') ||
        coalesce(' Sizes ' || (select string_agg(x, ', ') from jsonb_array_elements_text(f -> 'sizes') x) || '.', ''),
      'bullets', jsonb_build_array('Soft, breathable fabric', 'Easy care — machine wash', 'True to size'),
      'tags', jsonb_build_array(lower(coalesce(f ->> 'category', 'clothing')), lower(f ->> 'brand')));
  elsif action = 'ai_attributes' then
    res := jsonb_build_object('colours', f -> 'colours', 'category', f ->> 'category', 'note', 'Read from the SKUs; photo reading arrives with the AI model');
  else
    ok := false;   -- images need the AI model: refunded at once (PRD 14.4: failed generations are refunded)
    res := jsonb_build_object('note', 'Image generation starts when the AI model is connected. Credits refunded.');
    perform ledger.post_entry('reversal', 'ai-refund:' || job, now(), null, 'AI action refunded', jsonb_build_array(
      jsonb_build_object('org_id', null, 'account', 'qapda_ai_credits', 'side', 'debit', 'paise', cost),
      jsonb_build_object('org_id', org, 'account', 'wallet', 'side', 'credit', 'paise', cost)));
  end if;
  insert into engage.ai_jobs (id, org_id, product_id, action, cost_paise, status, result, created_by)
    values (job, org, product, action, case when ok then cost else 0 end, case when ok then 'done' else 'failed' end, res, auth.uid());
  return jsonb_build_object('job', job, 'status', case when ok then 'done' else 'failed' end, 'cost_paise', case when ok then cost else 0 end, 'result', res);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- WhatsApp: campaigns only by QAPDA or a brand (PRD 7.2); messages go to an outbox the WhatsApp provider sends from.
create table engage.campaigns (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid references identity.organisations(id),     -- null = QAPDA
  audience     text not null check (audience in ('shops', 'customers')),
  message      text not null check (length(message) between 5 and 1000),
  recipients   integer not null,
  cost_paise   bigint not null,
  created_by   uuid, created_at timestamptz not null default now()
);
create table engage.outbox (
  id           bigint generated always as identity primary key,
  campaign_id  uuid references engage.campaigns(id),
  phone        text not null,
  body         text not null,
  status       text not null default 'queued' check (status in ('queued', 'sent', 'failed')),
  created_at   timestamptz not null default now(),
  sent_at      timestamptz
);
alter table engage.campaigns enable row level security;
alter table engage.outbox enable row level security;
create policy campaigns_visible on engage.campaigns for select to authenticated using (identity.is_qapda_staff() or org_id = any (identity.my_org_ids()));
create policy outbox_visible on engage.outbox for select to authenticated using (identity.is_qapda_staff());
grant select on engage.campaigns, engage.outbox to authenticated;
grant all on all tables in schema engage to service_role;

create or replace function engage.send_campaign(org uuid, audience text, message text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare phones text[]; cid uuid := gen_random_uuid(); cost bigint;
begin
  if not config.switch_on('engage.whatsapp') then raise exception 'WhatsApp campaigns are not open yet'; end if;
  if org is null then
    if not identity.is_qapda_staff() then raise exception 'Only QAPDA or a brand can send campaigns'; end if;
  elsif not (identity.can_act(org, array['brand_owner']) and (select kind from identity.organisations where id = org) = 'brand') then
    raise exception 'Only QAPDA or a brand can send campaigns (shops cannot send broadcasts)';
  end if;
  if audience = 'shops' then
    phones := array(select distinct u.phone from identity.memberships m join identity.organisations o on o.id = m.org_id join auth.users u on u.id = m.user_id
                     where o.kind = 'franchisee' and o.status = 'approved' and m.role = 'franchisee_owner' and u.phone is not null);
  elsif audience = 'customers' then
    phones := array(select distinct phone from (select customer_phone phone from b2c.orders union select phone from pos.customers) x where phone is not null);
  else raise exception 'Choose shops or customers'; end if;
  if coalesce(array_length(phones, 1), 0) = 0 then raise exception 'Nobody to send to yet'; end if;
  cost := case when org is null then 0 else coalesce(array_length(phones, 1), 0) * (engage.rates() ->> 'whatsapp_message')::bigint end;
  if org is not null then perform engage.spend(org, cost, 'whatsapp', 'wa:' || cid, 'WhatsApp campaign'); end if;
  insert into engage.campaigns (id, org_id, audience, message, recipients, cost_paise, created_by) values (cid, org, audience, trim(message), array_length(phones, 1), cost, auth.uid());
  insert into engage.outbox (campaign_id, phone, body) select cid, p, trim(message) from unnest(phones) p;
  perform identity.audit(org, 'whatsapp_campaign', 'engage.campaigns:' || cid, null, jsonb_build_object('audience', audience, 'recipients', array_length(phones, 1), 'cost_paise', cost));
  return jsonb_build_object('campaign', cid, 'recipients', array_length(phones, 1), 'cost_paise', cost);
end $$;

-- The WhatsApp bot (PRD 7.1, 7.3): QAPDA products first, then the shop's own; orders go through the app link (gateway).
-- The provider's webhook will call this with the customer's message and shared location.
create or replace function engage.bot_reply(message text, lat double precision default null, lng double precision default null) returns text
language plpgsql stable security definer set search_path = '' as $$
declare t text := lower(trim(coalesce(message, ''))); cat jsonb; own jsonb; out text; app text := 'https://qapda-customer.vercel.app/shop';
begin
  if lat is null or lng is null then
    return 'Namaste! I am QAPDA. Share your location (📎 → Location) and I will show what shops near you have in stock.';
  end if;
  cat := b2c.nearby(lat, lng); own := b2c.nearby_own(lat, lng);
  if jsonb_array_length(cat) = 0 and jsonb_array_length(own) = 0 then return 'Sorry — no QAPDA shop near you sells online yet.'; end if;
  if t in ('hi', 'hello', 'menu', 'start', '') or t like '%catalog%' or t like '%show%' then
    out := 'From QAPDA brands near you:' || chr(10) ||
      coalesce((select string_agg((n) || '. ' || (x ->> 'name') || ' — from ₹' || ((select min((s ->> 'price_paise')::bigint) from jsonb_array_elements(x -> 'skus') s) / 100), chr(10))
                 from jsonb_array_elements(cat) with ordinality a(x, n) where n <= 10), '—');
    if jsonb_array_length(own) > 0 then
      out := out || chr(10) || chr(10) || 'From your local shops:' || chr(10) ||
        (select string_agg((x ->> 'name') || ' — ₹' || ((x ->> 'price_paise')::bigint / 100) || ' (' || (x ->> 'shop') || ')', chr(10)) from jsonb_array_elements(own) with ordinality a(x, n) where n <= 10);
    end if;
    return out || chr(10) || chr(10) || 'Order here (pay by UPI): ' || app;
  end if;
  return 'Reply "menu" to see what is in stock near you, or order here: ' || app;
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Payments: wallet recharges are captured like the rest.
create or replace function payments.capture(payment uuid, gateway_payment text) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments; fee bigint;
begin
  select * into p from payments.payments where id = payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.status = 'captured' then return; end if;
  if p.status <> 'created' then raise exception 'This payment already %', p.status; end if;
  fee := ((p.amount_paise * coalesce((payments.gateway() ->> 'fee_bps')::bigint, 200)) + 5000) / 10000;
  update payments.payments set status = 'captured', gateway_payment_id = gateway_payment, fee_paise = fee, decided_at = now() where id = payment;
  if p.purpose = 'pos_sale' then perform pos.payment_captured(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'refill' then perform orders.refill_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'due' then perform settle.due_paid(p.ref_id, payment, p.amount_paise);
  elsif p.purpose = 'b2c_order' then perform b2c.order_paid(p.ref_id, payment, p.amount_paise, fee);
  elsif p.purpose = 'wallet' then perform engage.recharge_paid(p.ref_id, payment, p.amount_paise);
  end if;
end $$;

create or replace function payments.test_decide(payment uuid, paid boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare p payments.payments;
begin
  if payments.gateway() ->> 'mode' <> 'mock' then raise exception 'Test payments are switched off'; end if;
  select * into p from payments.payments where id = payment;
  if p.id is null or p.gateway <> 'mock'
     or not (identity.can_act(p.org_id, array['franchisee_owner', 'cashier']) and p.purpose not in ('b2c_order', 'wallet')
             or p.purpose = 'b2c_order' and p.created_by = auth.uid()
             or p.purpose = 'wallet' and identity.can_act(p.org_id, array['brand_owner', 'accounts'])) then raise exception 'Payment not found'; end if;
  if paid then perform payments.capture(payment, 'pay_test_' || replace(gen_random_uuid()::text, '-', ''));
  else perform payments.fail(payment, 'Test: payment failed'); end if;
end $$;

-- Rate card: QAPDA staff.
create or replace function engage.set_rates(r jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare k text;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff set the rate card'; end if;
  for k in select jsonb_object_keys(r) loop
    if k not in ('ai_description', 'ai_attributes', 'ai_model_image', 'ai_background', 'whatsapp_message', 'low_balance_paise') or (r ->> k) !~ '^[0-9]{1,7}$' then
      raise exception 'Unknown rate or bad amount: %', k;
    end if;
  end loop;
  insert into config.settings (key, value, updated_by) values ('credit_rates', engage.rates() || r, auth.uid())
    on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  perform identity.audit(null, 'setting_change', 'config.settings:credit_rates', null, r);
end $$;

revoke execute on all functions in schema engage from public;
revoke execute on function catalog.product_facts(uuid) from public;
grant execute on function engage.rates(), engage.wallet(uuid), engage.recharge(uuid, bigint, text), engage.ai_run(uuid, uuid, text),
  engage.send_campaign(uuid, text, text), engage.bot_reply(text, double precision, double precision), engage.set_rates(jsonb) to authenticated;
grant execute on function engage.bot_reply(text, double precision, double precision) to anon;
grant execute on all functions in schema engage, catalog, payments to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('engage.wallet', null, false, 'Brand Panel: prepaid wallet, recharge through the gateway'),
  ('engage.ai', null, false, 'Brand Panel: AI listing actions charged from the wallet (built-in writer until the AI model is connected)'),
  ('engage.whatsapp', null, false, 'WhatsApp campaigns by QAPDA / brands (outbox until the WhatsApp provider is connected) and the bot');
