-- 0040 The shop's own products online: QAPDA's suggested online price and the quality watch (PRD 19.4, 17.3). Decision 0030.
-- Additive. Posts no money.
--  - QAPDA can suggest a different online price for a shop's own product; the shop accepts (its price changes) or keeps its own.
--  - Customers rate a delivered online order (1–5) and may complain about an item; QAPDA sees ratings and complaints per own
--    product and can pause its online listing after serious complaints (the shop is told why).

alter table catalog.own_items add column suggested_price_paise bigint check (suggested_price_paise > 0);
alter table catalog.own_items add column suggestion_note text;
alter table catalog.own_items add column suggested_at timestamptz;
alter table catalog.own_items drop constraint own_items_online_status_check;
alter table catalog.own_items add constraint own_items_online_status_check check (online_status in ('off', 'requested', 'approved', 'rejected', 'paused'));

create or replace function catalog.suggest_online_price(item uuid, paise bigint, note text) returns void
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff suggest prices'; end if;
  select * into it from catalog.own_items where id = item for update;
  if it.id is null then raise exception 'Product not found'; end if;
  if paise is null or paise <= 0 then raise exception 'Enter the suggested price'; end if;
  if it.mrp_paise is not null and paise > it.mrp_paise then raise exception 'The suggestion cannot be above the MRP'; end if;
  update catalog.own_items set suggested_price_paise = paise, suggestion_note = nullif(trim(note), ''), suggested_at = now() where id = item;
  perform identity.audit(it.org_id, 'own_price_suggested', 'catalog.own_items:' || item, jsonb_build_object('price_paise', it.price_paise), jsonb_build_object('suggested_paise', paise, 'note', note));
end $$;

-- The shop decides (PRD 17.3: "the retailer decides").
create or replace function catalog.answer_price_suggestion(item uuid, accept boolean) returns bigint
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items;
begin
  select * into it from catalog.own_items where id = item for update;
  if it.id is null or not identity.can_act(it.org_id, array['franchisee_owner']) then raise exception 'Product not found'; end if;
  if it.suggested_price_paise is null then raise exception 'No suggestion waiting'; end if;
  if accept then update catalog.own_items set price_paise = it.suggested_price_paise where id = item; end if;
  update catalog.own_items set suggested_price_paise = null, suggestion_note = null, suggested_at = null where id = item;
  perform identity.audit(it.org_id, case when accept then 'own_price_suggestion_accepted' else 'own_price_suggestion_kept' end, 'catalog.own_items:' || item,
    jsonb_build_object('price_paise', it.price_paise), jsonb_build_object('price_paise', case when accept then it.suggested_price_paise else it.price_paise end));
  return case when accept then it.suggested_price_paise else it.price_paise end;
end $$;

-- QAPDA pauses an online listing (quality), or lifts the pause. The shop sees the reason.
create or replace function catalog.pause_own_online(item uuid, pause boolean, reason_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare it catalog.own_items;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff pause listings'; end if;
  select * into it from catalog.own_items where id = item for update;
  if it.id is null then raise exception 'Product not found'; end if;
  if pause then
    if it.online_status <> 'approved' then raise exception 'Only a live online listing can be paused'; end if;
    if coalesce(length(trim(reason_text)), 0) < 5 then raise exception 'Tell the shop why'; end if;
    update catalog.own_items set online_status = 'paused', online_note = trim(reason_text) where id = item;
  else
    if it.online_status <> 'paused' then raise exception 'This listing is not paused'; end if;
    update catalog.own_items set online_status = 'approved', online_note = nullif(trim(reason_text), '') where id = item;
  end if;
  perform identity.audit(it.org_id, case when pause then 'own_online_paused' else 'own_online_resumed' end, 'catalog.own_items:' || item, null, jsonb_build_object('reason', reason_text));
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Customer feedback on an online order.
create table b2c.feedback (
  order_id    uuid primary key references b2c.orders(id),
  shop_id     uuid not null references identity.organisations(id),
  customer_id uuid not null,
  rating      integer not null check (rating between 1 and 5),
  comment     text check (length(comment) <= 500),
  complaint_lines uuid[] not null default '{}',     -- items the customer complains about
  created_at  timestamptz not null default now()
);
alter table b2c.feedback enable row level security;
create policy feedback_visible on b2c.feedback for select to authenticated
  using (identity.is_qapda_staff() or customer_id = auth.uid() or shop_id = any (identity.my_org_ids()));
grant select on b2c.feedback to authenticated;
grant all on b2c.feedback to service_role;

create or replace function b2c.rate_order(ord uuid, rating int, comment text, complaint_lines uuid[] default '{}') returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord;
  if o.id is null or o.customer_id is distinct from auth.uid() then raise exception 'Order not found'; end if;
  if o.status not in ('delivered', 'completed', 'returned') then raise exception 'You can rate an order once it is delivered'; end if;
  if rating is null or rating not between 1 and 5 then raise exception 'Choose 1 to 5 stars'; end if;
  if exists (select 1 from unnest(coalesce(complaint_lines, '{}')) x where not exists (select 1 from b2c.order_lines l where l.id = x and l.order_id = ord)) then
    raise exception 'Complain only about items in this order';
  end if;
  if cardinality(coalesce(complaint_lines, '{}')) > 0 and coalesce(length(trim(comment)), 0) < 5 then raise exception 'Tell us what was wrong'; end if;
  insert into b2c.feedback (order_id, shop_id, customer_id, rating, comment, complaint_lines)
    values (ord, o.shop_id, auth.uid(), rating, nullif(trim(comment), ''), coalesce(complaint_lines, '{}'))
    on conflict (order_id) do update set rating = excluded.rating, comment = excluded.comment, complaint_lines = excluded.complaint_lines, created_at = now();
end $$;

-- Quality watch for QAPDA: each own product sold online — orders, average rating, complaints (last 90 days).
create or replace function b2c.own_quality(days int default 90) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when identity.is_qapda_staff() then coalesce(jsonb_agg(x order by (x ->> 'complaints')::int desc, x ->> 'label'), '[]'::jsonb) end from (
    select jsonb_build_object('own_item_id', l.own_item_id, 'label', min(l.label), 'shop', min(g.name), 'shop_id', min(o.shop_id::text),
             'orders', count(distinct o.id),
             'avg_rating', round(avg(f.rating)::numeric, 1),
             'complaints', count(*) filter (where l.id = any (f.complaint_lines)),
             'last_complaint', max(f.comment) filter (where l.id = any (f.complaint_lines)),
             'online_status', min(i ->> 'online_status')) x
      from b2c.order_lines l join b2c.orders o on o.id = l.order_id join identity.organisations g on g.id = o.shop_id
      left join b2c.feedback f on f.order_id = o.id
      cross join lateral (select catalog.own_item_brief(l.own_item_id) i) b
     where l.own_item_id is not null and o.created_at > now() - make_interval(days => days) and o.status <> 'cancelled'
     group by l.own_item_id) q
$$;

grant execute on function catalog.suggest_online_price(uuid, bigint, text), catalog.answer_price_suggestion(uuid, boolean), catalog.pause_own_online(uuid, boolean, text),
  b2c.rate_order(uuid, int, text, uuid[]), b2c.own_quality(int) to authenticated;
grant execute on all functions in schema catalog, b2c to service_role;
