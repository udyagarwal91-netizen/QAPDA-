-- Checks for migration 0010: phone users get the internal label; real emails are left alone.
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000e9', '919000000099');
insert into auth.users (id, phone, email) values ('00000000-0000-0000-0000-0000000000ea', '919000000098', 'owner@brand.com');
do $$ begin
  assert (select email from auth.users where id = '00000000-0000-0000-0000-0000000000e9') = '919000000099@phone.qapda.invalid', 'phone user labelled';
  assert (select email from auth.users where id = '00000000-0000-0000-0000-0000000000ea') = 'owner@brand.com', 'real email untouched';
  assert (select count(*) from auth.users where phone is not null and email is null) = 0, 'every phone user has a label';
  update auth.users set phone = '919000000097' where id = '00000000-0000-0000-0000-0000000000e9';
  assert (select email from auth.users where id = '00000000-0000-0000-0000-0000000000e9') = '919000000097@phone.qapda.invalid', 'label follows a phone change';
  raise notice 'ok: phone users get an internal label for the authenticator app';
end $$;
