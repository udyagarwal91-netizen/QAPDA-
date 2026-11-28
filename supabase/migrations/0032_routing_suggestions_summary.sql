-- 0032 Online-order acceptance timer and re-routing (PRD 19.6), refill suggestions (19.3, 19.6 step 5), the shop's daily
-- WhatsApp summary (19.3) and photos on customer returns (PRD 9). Decision 0025. Additive.
-- Posts no money itself: a declined order that no other shop can take is cancelled through b2c.cancel (existing refund).
-- One money-relevant rule: a home shop that lets the timer run out or declines loses that order's referral share.

-- ---------------------------------------------------------------------------------------------------------
-- Offers: every time an online order is offered to a shop, and what the shop did.
alter table b2c.orders add column offered_at timestamptz;
alter table b2c.orders add column escalated_at timestamptz;        -- no other shop could take it: QAPDA follows up
create table b2c.offers (
  id          bigint generated always as identity primary key,
  order_id    uuid not null references b2c.orders(id),
  shop_id     uuid not null references identity.organisations(id),
  offered_at  timestamptz not null,
  outcome     text check (outcome in ('accepted', 'timeout', 'declined', 'cancelled')),
  decided_at  timestamptz,
  unique (order_id, shop_id)
);
alter table b2c.offers enable row level security;
create policy offers_visible on b2c.offers for select to authenticated using (identity.is_qapda_staff() or shop_id = any (identity.my_org_ids()));
grant select on b2c.offers to authenticated;
grant all on b2c.offers to service_role;

create or replace function b2c.accept_minutes() returns integer
language sql stable security definer set search_path = '' as $$
  select coalesce((b2c.terms() ->> 'accept_minutes')::int, 5)
$$;

-- Can this shop fill every brand line of the order from stock not promised to its other open orders?
create or replace function b2c.can_fill(shop uuid, ord uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from b2c.order_lines where order_id = ord and own_item_id is not null)
     and not exists (
       select 1 from (select sku_id, count(*) need from b2c.order_lines where order_id = ord and sku_id is not null group by sku_id) w
        where coalesce((select c.n from inventory.shop_sku_counts(shop) c where c.sku_id = w.sku_id), 0)
            - coalesce((select count(*) from b2c.order_lines ol join b2c.orders oo on oo.id = ol.order_id
                         where oo.shop_id = shop and oo.id <> ord and ol.sku_id = w.sku_id and ol.piece_serial is null
                           and oo.status in ('awaiting_payment', 'placed', 'accepted')), 0) < w.need)
$$;

-- Move a placed order to the nearest other shop that can fill it. Returns the new shop, or null if none.
create or replace function b2c.reroute(ord uuid, why text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders; nxt uuid; d int;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or o.status <> 'placed' then return null; end if;
  insert into b2c.offers (order_id, shop_id, offered_at) values (ord, o.shop_id, coalesce(o.offered_at, o.paid_at, o.created_at)) on conflict do nothing;
  update b2c.offers set outcome = why, decided_at = now() where order_id = ord and shop_id = o.shop_id and outcome is null;
  select s.org_id, b2c.distance_m(o.lat, o.lng, s.lat, s.lng) into nxt, d
    from b2c.shop_profiles s join identity.organisations g on g.id = s.org_id
   where s.online and g.status = 'approved' and b2c.distance_m(o.lat, o.lng, s.lat, s.lng) <= s.radius_m
     and not exists (select 1 from b2c.offers f where f.order_id = ord and f.shop_id = s.org_id)
     and b2c.can_fill(s.org_id, ord)
   order by 2 limit 1;
  if nxt is null then
    update b2c.orders set escalated_at = coalesce(escalated_at, now()) where id = ord;
    return null;
  end if;
  -- A home shop that was offered the order and did not take it earns no referral share on it (decision 0025).
  update b2c.orders set shop_id = nxt, distance_m = d, offered_at = now(),
         home_shop_id = case when home_shop_id = o.shop_id then null else home_shop_id end where id = ord;
  insert into b2c.offers (order_id, shop_id, offered_at) values (ord, nxt, now());
  return nxt;
end $$;

-- Scheduler (every minute): orders not accepted in time move on. Own-goods orders stay with their shop (only it has them).
create or replace function b2c.expire_offers(at timestamptz default now()) returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n int := 0;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run this'; end if;
  for r in select id from b2c.orders o where o.status = 'placed' and o.escalated_at is null
             and coalesce(o.offered_at, o.paid_at) <= at - make_interval(mins => b2c.accept_minutes())
             and not exists (select 1 from b2c.order_lines l where l.order_id = o.id and l.own_item_id is not null) loop
    perform b2c.reroute(r.id, 'timeout'); n := n + 1;
  end loop;
  return n;
end $$;

-- Shop declines (no stock on the shelf, closed): the order moves on, or is cancelled with a full refund if nobody can take it.
create or replace function b2c.decline(ord uuid, reason text) returns text
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Order not found'; end if;
  if o.status <> 'placed' then raise exception 'Only a new order can be declined'; end if;
  if coalesce(length(trim(reason)), 0) < 3 then raise exception 'Say why you cannot take it'; end if;
  perform identity.audit(o.shop_id, 'online_order_declined', 'b2c.orders:' || ord, null, jsonb_build_object('reason', trim(reason)));
  if b2c.reroute(ord, 'declined') is not null then return 'moved'; end if;
  perform b2c.cancel(ord, 'No nearby shop could take it: ' || trim(reason));
  update b2c.offers set outcome = 'cancelled' where order_id = ord and shop_id = o.shop_id and outcome = 'declined';
  return 'cancelled';
end $$;

-- Accept also closes the offer.
create or replace function b2c.accept(ord uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare o b2c.orders;
begin
  select * into o from b2c.orders where id = ord for update;
  if o.id is null or not identity.can_act(o.shop_id, array['franchisee_owner', 'cashier']) then raise exception 'Order not found'; end if;
  if o.status <> 'placed' then raise exception 'This order is %', o.status; end if;
  update b2c.orders set status = 'accepted', accepted_at = now() where id = ord;
  insert into b2c.offers (order_id, shop_id, offered_at, outcome, decided_at) values (ord, o.shop_id, coalesce(o.offered_at, o.paid_at, o.created_at), 'accepted', now())
    on conflict (order_id, shop_id) do update set outcome = 'accepted', decided_at = now();
end $$;

-- Acceptance rate per shop, last 30 days (territory condition: at least 90%, PRD 19.6).
create or replace function b2c.acceptance(days int default 30) returns jsonb
language sql stable security definer set search_path = '' as $$
  select case when identity.is_qapda_staff() then coalesce(jsonb_agg(jsonb_build_object('shop_id', x.shop_id, 'shop', g.name, 'offered', x.offered,
           'accepted', x.accepted, 'timeout', x.timeout, 'declined', x.declined,
           'rate_pct', case when x.offered > 0 then round(100.0 * x.accepted / x.offered) end) order by g.name), '[]'::jsonb) end
    from (select shop_id, count(*) offered, count(*) filter (where outcome = 'accepted') accepted, count(*) filter (where outcome = 'timeout') timeout,
                 count(*) filter (where outcome in ('declined', 'cancelled')) declined
            from b2c.offers where offered_at > now() - make_interval(days => days) and outcome is not null group by shop_id) x
    join identity.organisations g on g.id = x.shop_id
$$;

-- ---------------------------------------------------------------------------------------------------------
-- Sales by SKU, each module answering for its own tables (walls between modules).
create or replace function pos.sold_by_sku(shop uuid, since timestamptz, till timestamptz default now()) returns table (sku_id uuid, n integer)
language sql stable security definer set search_path = '' as $$
  select l.sku_id, count(*)::int from pos.sale_lines l join pos.sales s on s.id = l.sale_id
   where s.org_id = shop and s.status = 'completed' and s.completed_at >= since and s.completed_at < till and l.sku_id is not null and l.return_id is null
   group by l.sku_id
$$;
create or replace function pos.day_totals(shop uuid, since timestamptz, till timestamptz) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('bills', count(*), 'total_paise', coalesce(sum(total_paise), 0),
           'cash_paise', coalesce(sum(total_paise) filter (where method = 'cash'), 0),
           'digital_paise', coalesce(sum(total_paise) filter (where method <> 'cash'), 0))
    from pos.sales where org_id = shop and status = 'completed' and completed_at >= since and completed_at < till
$$;
create or replace function b2c.sold_by_sku(shop uuid, since timestamptz, till timestamptz default now()) returns table (sku_id uuid, n integer)
language sql stable security definer set search_path = '' as $$
  select l.sku_id, count(*)::int from b2c.order_lines l join b2c.orders o on o.id = l.order_id
   where o.shop_id = shop and o.delivered_at >= since and o.delivered_at < till and l.sku_id is not null and l.returned is null
   group by l.sku_id
$$;
-- Orders from this shop's territory that went to another shop for want of stock (PRD 19.6 step 5).
create or replace function b2c.missed_by_sku(shop uuid, since timestamptz) returns table (sku_id uuid, n integer)
language sql stable security definer set search_path = '' as $$
  select l.sku_id, count(*)::int from b2c.order_lines l join b2c.orders o on o.id = l.order_id
   where o.home_shop_id = shop and o.shop_id <> shop and o.created_at >= since and o.status <> 'cancelled' and l.sku_id is not null
   group by l.sku_id
$$;
create or replace function b2c.day_totals(shop uuid, since timestamptz, till timestamptz) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('orders', count(*), 'total_paise', coalesce(sum(items_paise - returned_paise), 0))
    from b2c.orders where shop_id = shop and delivered_at >= since and delivered_at < till
$$;

-- Refill suggestions: what sold (shop + online) or was missed online in the last 14 days, less what is on the shelf.
create or replace function orders.suggestions_for(shop uuid, days int default 14) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare since timestamptz := now() - make_interval(days => days);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('sku_id', x.sku_id, 'label', i ->> 'label', 'sold', x.sold, 'missed', x.missed, 'in_stock', x.stock,
             'suggest', x.sold + x.missed - x.stock)
             order by x.sold + x.missed - x.stock desc, i ->> 'label')
      from (select k.sku_id, sum(k.sold)::int sold, sum(k.missed)::int missed,
                   coalesce((select c.n from inventory.shop_sku_counts(shop) c where c.sku_id = k.sku_id), 0) stock
              from (select sku_id, n sold, 0 missed from pos.sold_by_sku(shop, since)
                    union all select sku_id, n, 0 from b2c.sold_by_sku(shop, since)
                    union all select sku_id, 0, n from b2c.missed_by_sku(shop, since)) k
             group by k.sku_id) x
      cross join lateral (select catalog.sku_sale_info(x.sku_id) i) s
     where x.sold + x.missed > x.stock and i is not null
     limit 20), '[]'::jsonb);
end $$;
create or replace function orders.refill_suggestions(shop uuid, days int default 14) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not (identity.is_qapda_staff() or identity.can_act(shop, array['franchisee_owner', 'cashier'])) then raise exception 'Not allowed'; end if;
  return orders.suggestions_for(shop, days);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Daily WhatsApp summary to each shop owner (PRD 19.3), queued in the outbox (sent once the WhatsApp provider is connected).
create table engage.summaries (
  shop_id  uuid not null references identity.organisations(id),
  day      date not null,
  body     text not null,
  created_at timestamptz not null default now(),
  primary key (shop_id, day)
);
alter table engage.summaries enable row level security;
create policy summaries_visible on engage.summaries for select to authenticated using (identity.is_qapda_staff() or shop_id = any (identity.my_org_ids()));
grant select on engage.summaries to authenticated;
grant all on engage.summaries to service_role;
alter table engage.outbox add column shop_id uuid references identity.organisations(id);

create or replace function engage.summary_text(shop uuid, day date) returns text
language plpgsql stable security definer set search_path = '' as $$
declare a timestamptz := (day::timestamp at time zone 'Asia/Kolkata'); b timestamptz := ((day + 1)::timestamp at time zone 'Asia/Kolkata');
  p jsonb := pos.day_totals(shop, a, b); o jsonb := b2c.day_totals(shop, a, b); top text; sug text;
  rs text := '₹';
begin
  select string_agg((i ->> 'label') || ' × ' || x.n, ', ' order by x.n desc) into top
    from (select sku_id, sum(n) n from (select * from pos.sold_by_sku(shop, a, b) union all select * from b2c.sold_by_sku(shop, a, b)) y group by sku_id order by 2 desc limit 3) x
    cross join lateral (select catalog.sku_sale_info(x.sku_id) i) s;
  select string_agg((e ->> 'label') || ' (' || (e ->> 'suggest') || ')', ', ') into sug
    from (select e from jsonb_array_elements(orders.suggestions_for(shop)) e limit 3) z;
  return 'QAPDA — ' || to_char(day, 'DD Mon') || chr(10) ||
    'Shop sales: ' || rs || to_char(((p ->> 'total_paise')::bigint) / 100.0, 'FM99,99,99,990') || ' (' || (p ->> 'bills') || ' bills; cash ' || rs ||
      to_char(((p ->> 'cash_paise')::bigint) / 100.0, 'FM99,99,99,990') || ', UPI/card ' || rs || to_char(((p ->> 'digital_paise')::bigint) / 100.0, 'FM99,99,99,990') || ')' || chr(10) ||
    'Online: ' || (o ->> 'orders') || ' delivered, ' || rs || to_char(((o ->> 'total_paise')::bigint) / 100.0, 'FM99,99,99,990') || chr(10) ||
    'Top sellers: ' || coalesce(top, '—') || chr(10) ||
    'Refill suggestions: ' || coalesce(sug, 'none today');
end $$;

-- Scheduler (21:05 IST): one summary per approved shop per day; idempotent.
create or replace function engage.daily_summaries(day date default (now() at time zone 'Asia/Kolkata')::date) returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; body text; n int := 0;
begin
  if auth.uid() is not null and not identity.is_qapda_staff() then raise exception 'Only QAPDA staff can run this'; end if;
  if not config.switch_on('engage.daily_summary') then return 0; end if;
  for r in select o.id, (select u.phone from identity.memberships m join auth.users u on u.id = m.user_id
                          where m.org_id = o.id and m.role = 'franchisee_owner' and u.phone is not null order by m.created_at limit 1) phone
             from identity.organisations o
            where o.kind = 'franchisee' and o.status = 'approved'
              and not exists (select 1 from engage.summaries s where s.shop_id = o.id and s.day = daily_summaries.day) loop
    if r.phone is null then continue; end if;
    body := engage.summary_text(r.id, day);
    insert into engage.summaries (shop_id, day, body) values (r.id, day, body);
    insert into engage.outbox (phone, body, shop_id) values (r.phone, body, r.id);
    n := n + 1;
  end loop;
  return n;
end $$;

-- The shop owner can see today's summary on screen at any time.
create or replace function engage.my_summary(shop uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  if not identity.can_act(shop, array['franchisee_owner']) then raise exception 'Not allowed'; end if;
  return engage.summary_text(shop, (now() at time zone 'Asia/Kolkata')::date);
end $$;

-- ---------------------------------------------------------------------------------------------------------
-- Photos on customer returns (PRD 9: "selects reason and uploads a photo"). Files: return-photos/<customer>/<return>/<name>.
alter table b2c.returns add column photos text[] not null default '{}';
create or replace function b2c.add_return_photos(ret uuid, paths text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare r b2c.returns; p text;
begin
  select * into r from b2c.returns where id = ret for update;
  if r.id is null or r.customer_id is distinct from auth.uid() then raise exception 'Return not found'; end if;
  if r.status <> 'requested' then raise exception 'Photos can be added only before QAPDA decides'; end if;
  foreach p in array coalesce(paths, '{}') loop
    if p !~ ('^' || auth.uid() || '/' || ret || '/[A-Za-z0-9._-]{1,80}$') then raise exception 'Bad photo path'; end if;
  end loop;
  if cardinality(r.photos) + cardinality(paths) > 4 then raise exception 'At most 4 photos'; end if;
  update b2c.returns set photos = photos || paths where id = ret;
end $$;

do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'storage') then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      values ('return-photos', 'return-photos', false, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
      on conflict (id) do nothing;
    execute $p$ create policy return_photos_upload on storage.objects for insert to authenticated
      with check (bucket_id = 'return-photos' and (storage.foldername(name))[1] = auth.uid()::text
                  and exists (select 1 from b2c.returns r where r.id::text = (storage.foldername(name))[2] and r.customer_id = auth.uid() and r.status = 'requested')) $p$;
    execute $p$ create policy return_photos_read on storage.objects for select to authenticated
      using (bucket_id = 'return-photos' and ((storage.foldername(name))[1] = auth.uid()::text or identity.is_qapda_staff()
             or exists (select 1 from b2c.returns r where r.id::text = (storage.foldername(name))[2] and r.shop_id = any (identity.my_org_ids())))) $p$;
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------------
revoke execute on function orders.suggestions_for(uuid, int), b2c.can_fill(uuid, uuid), b2c.reroute(uuid, text), b2c.expire_offers(timestamptz), pos.sold_by_sku(uuid, timestamptz, timestamptz),
  pos.day_totals(uuid, timestamptz, timestamptz), b2c.sold_by_sku(uuid, timestamptz, timestamptz), b2c.missed_by_sku(uuid, timestamptz),
  b2c.day_totals(uuid, timestamptz, timestamptz), engage.summary_text(uuid, date), engage.daily_summaries(date), b2c.accept_minutes() from public;
grant execute on function b2c.decline(uuid, text), b2c.accept(uuid), b2c.acceptance(int), b2c.accept_minutes(), orders.refill_suggestions(uuid, int),
  engage.my_summary(uuid), b2c.add_return_photos(uuid, text[]), b2c.expire_offers(timestamptz), engage.daily_summaries(date) to authenticated;
grant execute on all functions in schema b2c, pos, orders, engage to service_role;

insert into config.feature_switches (key, org_id, enabled, note) values
  ('engage.daily_summary', null, false, 'Daily WhatsApp summary to each shop owner (outbox until the WhatsApp provider is connected)');

do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('qapda-offer-timer', '* * * * *', 'select b2c.expire_offers()');
    perform cron.schedule('qapda-daily-summary', '35 15 * * *', 'select engage.daily_summaries()');
  end if;
exception when others then raise notice 'Scheduler not set up here: %', sqlerrm;
end $$;
