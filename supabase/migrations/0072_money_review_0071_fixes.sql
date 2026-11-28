-- 0072 Fixes from the money review of 0071 (docs/reviews/money-review-pr2.md, "Review of 0071"). Additive.
-- No new business rule: decision 0042 as written. Posts no ledger entry and moves no money. MONEY CODE: needs its own
-- fresh review before merge (CLAUDE.md rule 8).
--   W1  The sweep's two lists (open_gateway_payments, closed_gateway_payments) stamp gateway_checked_at on every row they
--       hand out. When the 100-second budget (review of 0069, V2) stopped the run before a row was asked about, the row
--       still looked "asked". A payment just paid then lost its place at the front of the closed list (the V1 fix), and
--       an open payment went to the back of the rotation. That happens under load, which is exactly when the budget is
--       reached. The Razorpay function now hands back the rows it did not ask about, and they are marked "never asked",
--       so they come first on the next run. Only the sweep's own bookkeeping column changes.

create or replace function payments.gateway_not_checked(ids uuid[]) returns int
language plpgsql volatile security definer set search_path = '' as $$
declare n int;
begin
  if ids is null or cardinality(ids) = 0 then return 0; end if;
  if cardinality(ids) > 200 then raise exception 'Too many payments'; end if;
  -- Only rows this run stamped a moment ago; a row asked about by another run since is left as it is.
  update payments.payments set gateway_checked_at = null
   where id = any (ids) and gateway = 'razorpay' and gateway_checked_at > now() - interval '5 minutes';
  get diagnostics n = row_count;
  return n;
end $$;

revoke execute on function payments.gateway_not_checked(uuid[]) from public, anon, authenticated;
grant execute on function payments.gateway_not_checked(uuid[]) to service_role;
