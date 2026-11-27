-- 0046 Tidy grants (money review of 0038–0044, note 6). Additive. No behaviour change: each function already checks for
-- staff, admin or the shop owner; this only stops PUBLIC from calling them at all.
revoke execute on function settle.start_payout(uuid), settle.approve_payout(uuid), settle.set_approval_threshold(bigint),
  settle.approval_threshold(), settle.my_fee(uuid) from public;
grant execute on function settle.start_payout(uuid), settle.approve_payout(uuid), settle.set_approval_threshold(bigint),
  settle.approval_threshold(), settle.my_fee(uuid) to authenticated, service_role;
