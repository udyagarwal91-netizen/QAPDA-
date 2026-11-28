-- 0063 A disputed due does not block Refill, and the shop gets 3 fresh days after QAPDA decides (Param, 28 Nov 2026:
-- "A"; money review of 0060, Q1; decision 0040). Additive. MONEY CODE: fresh review before merge (rule 8). Posts no entry.

-- Refill is blocked only by an overdue due that is not under an open dispute (otherwise as 0022).
create or replace function settle.refill_blocked(shop uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from settle.statements s where s.org_id = shop and s.direction = 'due' and s.status in ('open', 'part_recovered')
                   and s.due_by < now() and not settle.disputed(s.id))
     and ledger.balance(shop, 'franchisee_payable') < 0
$$;

-- Deciding a dispute on an open due restarts its 3 days to pay from the decision (otherwise as 0060).
-- (If QAPDA decides for the shop, staff cancel the statement as before; the restart then does not matter.)
create or replace function settle.decide_dispute(statement uuid, decision_text text) returns void
language plpgsql security definer set search_path = '' as $$
declare d settle.disputes; s settle.statements;
begin
  if not identity.is_qapda_staff() then raise exception 'Only QAPDA staff decide disputes'; end if;
  select * into d from settle.disputes where statement_id = statement for update;
  if d.statement_id is null or d.status <> 'open' then raise exception 'No open dispute on this statement'; end if;
  if coalesce(length(trim(decision_text)), 0) < 5 then raise exception 'Write the decision'; end if;
  update settle.disputes set status = 'decided', decision = trim(decision_text), decided_by = auth.uid(), decided_at = now() where statement_id = statement;
  select * into s from settle.statements where id = statement for update;
  if s.direction = 'due' and s.status = 'open' then
    update settle.statements set due_by = greatest(coalesce(due_by, now()), now() + interval '3 days') where id = statement;
  end if;
  perform identity.audit(d.org_id, 'statement_dispute_decided', 'settle.statements:' || statement, null,
    jsonb_build_object('decision', trim(decision_text), 'new_due_by', case when s.direction = 'due' and s.status = 'open' then now() + interval '3 days' end));
end $$;
