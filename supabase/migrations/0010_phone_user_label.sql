-- 0010 Authenticator set-up for phone-only users (additive).
-- Supabase names each authenticator-app entry after the user's email and refuses to create the QR code when there is
-- none ("Error generating QR Code"). QAPDA users log in by phone only (decision 0005), so every phone user gets an
-- internal label '<phone>@phone.qapda.invalid'. The '.invalid' domain is reserved and can never receive mail; email
-- login is switched off, so this label is never used to log in.

create or replace function identity.label_phone_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.phone is not null and new.phone <> '' and (new.email is null or new.email = '' or new.email like '%@phone.qapda.invalid') then
    new.email := new.phone || '@phone.qapda.invalid';
  end if;
  return new;
end $$;
revoke execute on function identity.label_phone_user() from public;

drop trigger if exists label_phone_user on auth.users;
create trigger label_phone_user before insert or update of phone on auth.users
  for each row execute function identity.label_phone_user();

-- Users who already exist.
update auth.users set email = phone || '@phone.qapda.invalid'
  where phone is not null and phone <> '' and (email is null or email = '');
