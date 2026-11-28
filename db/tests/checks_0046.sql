-- Checks for migration 0046: settlement functions are not callable by PUBLIC / anon.
reset role;
do $$ begin
  assert not has_function_privilege('anon', 'settle.start_payout(uuid)', 'execute'), 'anon cannot start payouts';
  assert not has_function_privilege('anon', 'settle.set_approval_threshold(bigint)', 'execute'), 'anon cannot change the threshold';
  assert has_function_privilege('authenticated', 'settle.start_payout(uuid)', 'execute'), 'staff app can';
  raise notice 'ok: settlement functions are closed to the public';
end $$;
