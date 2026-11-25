-- 0009 "My sessions" list and attaching uploaded KYC documents (specs/auth; additive).

-- The devices this user is logged in on (PRD 23: users can see active sessions and log out other devices;
-- logging out others is done with Supabase's own sign-out for "others").
create or replace function identity.my_sessions()
returns table (id uuid, created_at timestamptz, last_active timestamptz, user_agent text, ip text)
language sql stable security definer set search_path = '' as $$
  select s.id, s.created_at, coalesce(s.refreshed_at::timestamptz, s.updated_at, s.created_at), s.user_agent, host(s.ip)
  from auth.sessions s where s.user_id = auth.uid()
  order by 3 desc
$$;

-- KYC files are uploaded after the organisation exists (they live under its folder); this adds their paths to the
-- application waiting for review. Only the owner, only paths inside the organisation's own folder.
create or replace function identity.attach_kyc_documents(target uuid, paths text[])
returns void language plpgsql security definer set search_path = '' as $$
declare app uuid;
begin
  if not exists (select 1 from identity.memberships m where m.user_id = auth.uid() and m.org_id = target
                 and m.role in ('brand_owner', 'franchisee_owner')) then
    raise exception 'Only the owner can add KYC documents';
  end if;
  if exists (select 1 from unnest(paths) p where p not like target::text || '/%' or p like '%..%') then
    raise exception 'Documents must be in this organisation''s folder';
  end if;
  select id into app from identity.kyc_applications where org_id = target and status = 'submitted' for update;
  if app is null then raise exception 'No KYC application is waiting for review'; end if;
  update identity.kyc_applications set documents = documents || paths where id = app;
  perform identity.audit(target, 'kyc_documents', 'identity.kyc_applications:' || app, null, to_jsonb(paths));
end $$;

revoke execute on function identity.my_sessions(), identity.attach_kyc_documents(uuid, text[]) from public;
grant execute on function identity.my_sessions(), identity.attach_kyc_documents(uuid, text[]) to authenticated, service_role;
