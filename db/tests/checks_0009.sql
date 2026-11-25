-- Checks for migration 0009: own sessions only; KYC documents only into your own folder.
insert into auth.sessions (user_id, user_agent, ip) values
  ('00000000-0000-0000-0000-0000000000a1', 'Chrome on Windows', '10.0.0.1'),
  ('00000000-0000-0000-0000-0000000000a1', 'Safari on iPhone', '10.0.0.2'),
  ('00000000-0000-0000-0000-0000000000b1', 'Chrome on Mac', '10.0.0.3');
insert into identity.kyc_applications (org_id, submitted_by, details)
  values ('10000000-0000-0000-0000-00000000000b', '00000000-0000-0000-0000-0000000000b1', '{}');

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  assert (select count(*) from identity.my_sessions()) = 2, 'brand A owner sees his own two devices only';
  raise notice 'ok: my sessions lists only my own devices';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  begin
    perform identity.attach_kyc_documents('10000000-0000-0000-0000-00000000000b', array['10000000-0000-0000-0000-00000000000a/gst.pdf']);
    raise exception 'FAIL: attached a file from another organisation''s folder';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin
    perform identity.attach_kyc_documents('10000000-0000-0000-0000-00000000000b', array['10000000-0000-0000-0000-00000000000b/../x']);
    raise exception 'FAIL: attached a path that climbs out of the folder';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform identity.attach_kyc_documents('10000000-0000-0000-0000-00000000000b', array['10000000-0000-0000-0000-00000000000b/gst.pdf']);
  assert (select documents from identity.kyc_applications where org_id = '10000000-0000-0000-0000-00000000000b')
         = array['10000000-0000-0000-0000-00000000000b/gst.pdf'], 'document attached';
  raise notice 'ok: KYC documents attach only from the organisation''s own folder';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$ begin
  begin
    perform identity.attach_kyc_documents('10000000-0000-0000-0000-00000000000b', array['10000000-0000-0000-0000-00000000000b/x.pdf']);
    raise exception 'FAIL: brand A attached documents to brand B';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: another brand cannot attach documents';
end $$;
reset role;
