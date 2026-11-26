-- Checks for migration 0013: fee by bank transfer, staff confirmation, ledger posting, limit = 2 × fee.
-- Users: f1 franchisee F owner (approved), b1 brand B owner, c1 QAPDA admin, d1 QAPDA ops.
update config.feature_switches set enabled = true where key = 'franchise.fee_payment' and org_id is null;
insert into auth.users (id, phone) values ('00000000-0000-0000-0000-0000000000f2', '919000000032');
insert into identity.organisations (id, kind, name, status) values ('10000000-0000-0000-0000-0000000000f2', 'franchisee', 'Pending Shop', 'pending');
insert into identity.memberships (user_id, org_id, role) values ('00000000-0000-0000-0000-0000000000f2', '10000000-0000-0000-0000-0000000000f2', 'franchisee_owner');

set role authenticated;
select set_config('request.jwt.claims', '{"aal":"aal2"}', false);

-- A shop still waiting for KYC approval cannot pay yet (PRD 3.1).
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f2', false);
do $$ begin
  begin
    perform franchise.claim_fee_payment('10000000-0000-0000-0000-0000000000f2', (select id from franchise.fee_tiers where fee_paise = 1000000), 'UTR12345678', current_date);
    raise exception 'FAIL: pending shop claimed a fee';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: only approved shops can pay the fee';
end $$;

-- Franchisee F joins at the ₹10,000 tier.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare t10 uuid := (select id from franchise.fee_tiers where fee_paise = 1000000); claim uuid; st jsonb; begin
  begin perform franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', t10, 'abc', current_date); raise exception 'FAIL: bad UTR';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', t10, 'UTR12345678', (now() at time zone 'Asia/Kolkata')::date + 1); raise exception 'FAIL: future date';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  claim := franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', t10, ' hdfc-r5202611250001 ', current_date);
  assert (select amount_paise from franchise.fee_claims where id = claim) = 1000000, 'amount is the tier fee, worked out by the system';
  assert (select utr from franchise.fee_claims where id = claim) = 'HDFCR5202611250001', 'UTR cleaned up';
  begin perform franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', t10, 'UTR99999999', current_date); raise exception 'FAIL: second open claim';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  st := franchise.fee_state('10000000-0000-0000-0000-00000000000f');
  assert (st ->> 'limit_paise')::bigint = 0 and st -> 'open_claim' is not null, 'no limit until QAPDA confirms';
  begin perform franchise.confirm_fee_claim(claim, 'self'); raise exception 'FAIL: franchisee confirmed his own payment';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform set_config('qapda.claim', claim::text, false);
  raise notice 'ok: claim checks the UTR and date, the amount is worked out, one open claim, no self-confirmation';
end $$;

-- QAPDA Ops confirms: the ledger entry is posted and balances; the limit becomes ₹20,000.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000d1', false);
do $$ declare claim uuid := current_setting('qapda.claim')::uuid; e uuid; begin
  e := franchise.confirm_fee_claim(claim, 'Seen in HDFC statement');
  assert (select kind from ledger.journal_entries where id = e) = 'franchisee_fee_paid', 'fee entry posted';
  assert (select sum(case side when 'debit' then paise else -paise end) from ledger.journal_lines where entry_id = e) = 0, 'entry balances';
  assert (select string_agg(a.kind || ':' || l.side || ':' || l.paise, ' ' order by l.side desc) from ledger.journal_lines l
          join ledger.accounts a on a.id = l.account_id where l.entry_id = e) = 'escrow_cash:debit:1000000 franchisee_fee_held:credit:1000000',
         'debit escrow cash, credit franchisee fee held — same as core/ledger franchiseeFeePaid';
  assert (franchise.fee_state('10000000-0000-0000-0000-00000000000f') ->> 'limit_paise')::bigint = 2000000, 'limit ₹20,000';
  begin perform franchise.confirm_fee_claim(claim, 'again'); raise exception 'FAIL: confirmed twice';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: QAPDA confirms; ledger entry balances and posts once; limit = 2 × fee';
end $$;

-- Upgrade to ₹50,000: pays only the ₹40,000 difference (PRD 18.3); the same UTR cannot be reused.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ declare t50 uuid := (select id from franchise.fee_tiers where fee_paise = 5000000); claim uuid; begin
  begin perform franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', t50, 'HDFCR5202611250001', current_date); raise exception 'FAIL: UTR reused';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', (select id from franchise.fee_tiers where fee_paise = 1000000), 'UTR55555555', current_date); raise exception 'FAIL: same tier again';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  claim := franchise.claim_fee_payment('10000000-0000-0000-0000-00000000000f', t50, 'UTR55555555', current_date - 2);
  assert (select amount_paise = 4000000 and kind = 'upgrade' from franchise.fee_claims where id = claim), 'upgrade pays the difference';
  perform set_config('qapda.claim2', claim::text, false);
  raise notice 'ok: upgrade pays only the difference; a bank reference cannot be reused';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  begin perform franchise.reject_fee_claim(current_setting('qapda.claim2')::uuid, ''); raise exception 'FAIL: rejected without reason';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  perform franchise.reject_fee_claim(current_setting('qapda.claim2')::uuid, 'Not in the bank statement — check the UTR');
  assert (franchise.fee_state('10000000-0000-0000-0000-00000000000f') ->> 'limit_paise')::bigint = 2000000, 'rejected upgrade changes nothing';
  assert (franchise.fee_state('10000000-0000-0000-0000-00000000000f') -> 'last_rejection' ->> 'note') like 'Not in the bank%', 'shop sees the reason';
  perform config.set_setting('qapda_bank_account', '{"account_name":"QAPDA LLP","account_number":"000123456789","ifsc":"HDFC0001234","bank":"HDFC Bank"}');
  raise notice 'ok: rejecting needs a reason the shop sees; staff set the bank details';
end $$;

-- Others: brand B cannot see F's claims or fee state; F cannot change settings; nobody can edit a claim.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);
do $$ begin
  assert (select count(*) from franchise.fee_claims) = 0, 'brand B sees no fee claims';
  begin perform franchise.fee_state('10000000-0000-0000-0000-00000000000f'); raise exception 'FAIL: brand B read F''s fee';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  raise notice 'ok: other organisations cannot see a franchisee''s fee';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert (select value ->> 'ifsc' from config.settings where key = 'qapda_bank_account') = 'HDFC0001234', 'shop sees where to pay';
  begin perform config.set_setting('qapda_bank_account', '{"account_name":"Fraud","account_number":"1","ifsc":"X"}'); raise exception 'FAIL: shop changed QAPDA bank details';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin update franchise.fee_claims set amount_paise = 1; raise exception 'FAIL: claim edited';
  exception when insufficient_privilege then null; end;
  raise notice 'ok: only QAPDA sets its bank details; claims cannot be edited by apps';
end $$;
reset role;
do $$ begin
  assert (select count(*) from audit.events where action in ('fee_claim', 'fee_confirmed', 'fee_rejected', 'setting_change')) = 5, 'fee actions audited';
  raise notice 'ok: every fee action is in the audit log';
end $$;
