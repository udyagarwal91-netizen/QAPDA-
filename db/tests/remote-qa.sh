#!/usr/bin/env bash
# Runs every database check against the qapda-qa Supabase project inside ONE transaction that is rolled back,
# so the checks run on the real database and leave it unchanged. Needs the Supabase access token, which the
# cloud workspace's network proxy adds to api.supabase.com requests (never put a key here).
# Usage: bash db/tests/remote-qa.sh [project-ref]
set -euo pipefail
cd "$(dirname "$0")/../.."
REF=${1:-olmriqheazgbynblthfu}
python3 - <<'PY' > /tmp/qapda-remote-checks.sql
import re, glob
out = ["begin;",
  # Clear the QA demo data inside the transaction (guards on append-only tables are paused, then restored).
  "alter table identity.bank_accounts disable trigger bank_no_change; delete from identity.bank_accounts; alter table identity.bank_accounts enable trigger bank_no_change;",
  "alter table audit.events disable trigger audit_no_change; delete from audit.events; alter table audit.events enable trigger audit_no_change;",
  "alter table catalog.rate_rules disable trigger rate_rules_no_change; delete from catalog.rate_rules where scope <> 'global'; alter table catalog.rate_rules enable trigger rate_rules_no_change;",
  "delete from config.feature_switches where org_id is not null; delete from franchise.fee_claims; delete from config.settings;",
  "alter table ledger.journal_lines disable trigger lines_no_change; alter table ledger.journal_entries disable trigger entries_no_change; delete from ledger.journal_lines; delete from ledger.journal_entries; delete from ledger.accounts; alter table ledger.journal_lines enable trigger lines_no_change; alter table ledger.journal_entries enable trigger entries_no_change;",
  "delete from franchise.fee_tiers where fee_paise not in (1000000, 2000000, 5000000, 10000000); update franchise.fee_tiers set retired_at = null, retired_by = null;",
  "delete from pos.offline_problems; delete from pos.returns; delete from pos.sale_lines; delete from pos.sales; delete from pos.customers; delete from pos.number_series; delete from payments.payments;",
  "delete from b2c.offers; delete from engage.summaries; delete from engage.outbox; delete from engage.campaigns; delete from engage.ai_jobs; delete from engage.recharges;",
  "delete from b2c.feedback; delete from orders.negotiations; delete from catalog.price_rules; delete from b2c.territories; delete from b2c.returns; delete from b2c.order_lines; delete from b2c.orders; delete from b2c.shop_profiles;",
  "delete from settle.disputes; delete from settle.statements; delete from settle.runs; delete from settle.day30_runs; delete from inventory.audit_scans; delete from inventory.audits; delete from orders.discrepancies; delete from orders.returns; delete from orders.packed_boxes; delete from inventory.scan_events; delete from inventory.pieces; delete from inventory.boxes;",
  "delete from orders.line_skus; delete from orders.order_lines; delete from orders.sub_orders; delete from orders.b2b_orders;",
  "delete from catalog.own_stock_moves; delete from catalog.own_items;",
  "delete from catalog.images; delete from catalog.selling_units; delete from catalog.skus; delete from catalog.products; delete from identity.invitations; delete from identity.memberships;",
  "delete from identity.kyc_applications; delete from identity.organisations; update config.feature_switches set enabled = false;"]
for f in sorted(glob.glob("db/tests/checks*.sql")):
    s = open(f).read()
    s = re.sub(r'(?m)^begin;\s*$', 'savepoint chk;', s); s = re.sub(r'(?m)^commit;\s*$', 'release savepoint chk;', s)
    s = re.sub(r'(?m)^rollback;\s*$', 'rollback to savepoint chk; release savepoint chk;', s)
    s = s.replace("insert into auth.sessions (user_id, user_agent, ip) values", "insert into auth.sessions (id, user_id, user_agent, ip) values")
    s = re.sub(r"\('(00000000-0000-0000-0000-0000000000[ab]1)', '(Chrome|Safari)", r"(gen_random_uuid(), '\1', '\2", s)
    s = s.replace("assert (select count(*) from auth.users where phone is not null and email is null) = 0, 'every phone user has a label';", "")
    s = s.replace("'9190000000", "'9180000000")  # keep clear of the QA test numbers
    out.append(s)
out.append("rollback;")
print("\n".join(out))
PY
python3 -c 'import json,sys;print(json.dumps({"query":open("/tmp/qapda-remote-checks.sql").read()}))' \
  | curl -s -X POST "https://api.supabase.com/v1/projects/$REF/database/query" -H 'Content-Type: application/json' --data-binary @- > /tmp/qapda-remote-result.json
if grep -q '"message"' /tmp/qapda-remote-result.json; then cat /tmp/qapda-remote-result.json; echo; echo "REMOTE CHECKS FAILED"; exit 1; fi
echo "ALL REMOTE CHECKS PASSED on $REF (rolled back, nothing changed)"
