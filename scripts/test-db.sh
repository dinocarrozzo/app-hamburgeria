#!/usr/bin/env bash
# Esegue i test pgTAP su un Postgres 16 locale (niente Docker).
# Uso: bash scripts/test-db.sh [file.sql ...]
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/pg-local.sh
source "$ROOT/scripts/lib/pg-local.sh"
DB=hamburgeria_test

pg_start || exit 2
pg_fresh_db "$DB" || exit 2
pg_apply "$DB" "$ROOT/supabase/tests/support/bootstrap.sql"
shopt -s nullglob
for m in "$ROOT"/supabase/migrations/*.sql; do pg_apply "$DB" "$m"; done

if [ "$#" -gt 0 ]; then files=("$@"); else files=("$ROOT"/supabase/tests/*.sql); fi

total=0; passed=0
for f in "${files[@]}"; do
  total=$((total+1))
  out=$( { cat "$f"; printf '\nrollback;\n'; } | PGOPTIONS='-c client_min_messages=warning' pgsql -A -t -d "$DB" -v ON_ERROR_STOP=0 -v ROOT="$ROOT" -f - 2>&1 | grep -v 'there is no transaction in progress' )
  oks=$(printf '%s\n' "$out" | grep -c '^ok ' || true)
  if [ "$oks" -eq 0 ] \
     || printf '%s\n' "$out" | grep -Eq 'not ok|# Looks like|ERROR:|psql:.*(ERROR|FATAL)'; then
    echo "FAIL $f"
    printf '%s\n' "$out" | sed 's/^/    /'
  else
    passed=$((passed+1))
    echo "ok   $f ($oks asserzioni)"
  fi
done
echo "$passed/$total file passati"
[ "$passed" -eq "$total" ]
