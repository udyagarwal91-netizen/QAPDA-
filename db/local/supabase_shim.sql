-- LOCAL TESTING ONLY. Supabase provides these in the real project.
-- Recreates the parts of Supabase that our migrations depend on, so the
-- migrations and security rules can be tested on plain Postgres.
create schema if not exists auth;

do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;

create table if not exists auth.users (id uuid primary key, phone text, email text);
create table if not exists auth.sessions (
  id uuid primary key default gen_random_uuid(), user_id uuid not null, created_at timestamptz default now(),
  updated_at timestamptz, refreshed_at timestamp, user_agent text, ip inet);

create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

-- auth.jwt(): the token's claims (aal = second factor passed, amr = how and when).
create or replace function auth.jwt() returns jsonb language sql stable as $$
  select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;

grant usage on schema auth to authenticated, anon, service_role;
grant execute on function auth.jwt() to authenticated, anon, service_role;
grant execute on function auth.uid() to authenticated, anon, service_role;
