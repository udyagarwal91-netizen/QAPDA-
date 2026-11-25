#!/usr/bin/env bash
# Applies every migration to a throwaway local Postgres and runs the security checks.
# Usage: pnpm db:test
set -euo pipefail
cd "$(dirname "$0")/../.."
PGBIN=${PGBIN:-$(ls -d /usr/lib/postgresql/*/bin 2>/dev/null | sort -V | tail -1)}
PORT=${PGTEST_PORT:-54329}
DIR=$(mktemp -d)
AS=()
# Postgres refuses to run as root; use the postgres system user when we are root.
if [ "$(id -u)" = 0 ]; then chown postgres "$DIR"; AS=(runuser -u postgres --); fi
"${AS[@]}" "$PGBIN/initdb" -D "$DIR/data" -A trust -U postgres >/dev/null
"${AS[@]}" "$PGBIN/pg_ctl" -D "$DIR/data" -o "-p $PORT -k /tmp" -l "$DIR/log" -w start >/dev/null
trap '"${AS[@]}" "$PGBIN/pg_ctl" -D "$DIR/data" -m fast stop >/dev/null; rm -rf "$DIR"' EXIT
PSQL=(psql -h /tmp -p "$PORT" -U postgres -v ON_ERROR_STOP=1 -q -X)
"${PSQL[@]}" -c "create database qapda_test" postgres
"${PSQL[@]}" -d qapda_test -f db/local/supabase_shim.sql
for f in supabase/migrations/*.sql; do
  echo "apply $f"
  "${PSQL[@]}" -d qapda_test -f "$f"
done
echo "run security and ledger checks"
for f in db/tests/checks*.sql; do
  echo "run $f"
  "${PSQL[@]}" -d qapda_test -f "$f"
done
echo "ALL DATABASE CHECKS PASSED"
