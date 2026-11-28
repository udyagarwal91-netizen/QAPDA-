-- Fresh money review of 0061: opening + lines = closing, and closing − on earlier statements = amount, for a brand, a shop
-- and a rider over five weekly runs (paid, voided and part-recovered statements, a shop going from payout to due).
reset role;
insert into identity.organisations (id, kind, name, status) values
 ('20000000-0000-0000-0000-0000000000a1','brand','B probe','approved'),
 ('20000000-0000-0000-0000-0000000000a2','franchisee','S probe','approved'),
 ('20000000-0000-0000-0000-0000000000a3','rider','R probe','approved');
create or replace function pg_temp.mv(k text, org uuid, acct text, p bigint, at timestamptz) returns void language sql as $$
  select ledger.post_entry('online_sale', k, at, null, 'probe', jsonb_build_array(
    jsonb_build_object('org_id', null, 'account', 'collections_pending', 'side', case when p>0 then 'debit' else 'credit' end, 'paise', abs(p)),
    jsonb_build_object('org_id', org, 'account', acct, 'side', case when p>0 then 'credit' else 'debit' end, 'paise', abs(p))))
$$;
set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
reset role;
do $$ declare B uuid:='20000000-0000-0000-0000-0000000000a1'; S uuid:='20000000-0000-0000-0000-0000000000a2'; R uuid:='20000000-0000-0000-0000-0000000000a3';
  t0 timestamptz := now() - interval '40 days'; st record; l jsonb; sl bigint; n int := 0; begin
  -- week 1
  perform pg_temp.mv('p1',B,'brand_payable',300000,t0+interval '1 day');
  perform pg_temp.mv('p2',S,'franchisee_payable',300000,t0+interval '1 day');
  perform pg_temp.mv('p3',R,'rider_payable',5000,t0+interval '1 day');
  set local role authenticated; perform settle.run_week(t0+interval '7 day'); reset role;
  -- week 2: brand paid A (payout entry), shop A voided, rider more
  perform pg_temp.mv('p4',B,'brand_payable',-300000,t0+interval '8 day');
  update settle.statements set status='paid' where org_id=B;
  update settle.statements set status='void' where org_id=S;
  perform pg_temp.mv('p5',B,'brand_payable',100000,t0+interval '9 day');
  perform pg_temp.mv('p6',S,'franchisee_payable',200000,t0+interval '9 day');
  perform pg_temp.mv('p7',R,'rider_payable',3000,t0+interval '9 day');
  set local role authenticated; perform settle.run_week(t0+interval '14 day'); reset role;
  -- week 3: shop goes into due (returns)
  perform pg_temp.mv('p8',S,'franchisee_payable',-500000,t0+interval '15 day');  -- shop's 5000 paid out
  update settle.statements set status='paid' where org_id=S and status='open';
  perform pg_temp.mv('p9',S,'franchisee_payable',-300000,t0+interval '16 day');  -- returns -> -3000
  set local role authenticated; perform settle.run_week(t0+interval '21 day'); reset role;
  -- week 4: due part-recovered 1000
  perform pg_temp.mv('p10',S,'franchisee_payable',100000,t0+interval '22 day');
  update settle.statements set status='part_recovered' where org_id=S and direction='due';
  perform pg_temp.mv('p11',R,'rider_payable',1000,t0+interval '23 day');
  set local role authenticated; perform settle.run_week(t0+interval '28 day'); perform settle.run_week(t0+interval '35 day'); reset role;
  for st in select z.* from settle.statements z where z.org_id in (B,S,R) order by z.org_id, z.amount_paise loop
    set local role authenticated; l := settle.statement_lines(st.id); reset role;
    select coalesce(sum((x->>'paise')::bigint),0) into sl from jsonb_array_elements(l->'lines') x;
    
    assert (l->>'opening_paise')::bigint + sl = (l->>'closing_paise')::bigint, 'tie1 '||l;
    assert (case when st.direction='payout' then 1 else -1 end)*(l->>'closing_paise')::bigint - (l->>'on_earlier_statements_paise')::bigint = st.amount_paise, 'tie2 '||l;
    assert (l->>'on_earlier_statements_paise')::bigint >= 0, 'neg '||l;
    n := n+1;
  end loop;
  raise notice 'ok: % statements over five runs tie opening + lines = closing and closing − earlier = amount', n;
end $$;
