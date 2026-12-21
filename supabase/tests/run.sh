#!/usr/bin/env bash
# Applies baseline 01–08 (no seed data) + migrations 09 and 10 to a throwaway
# Postgres 16 (Docker) with a minimal Supabase stub, then checks the security
# rules and RPCs (10_tests.sql: 09, 11_whatsapp_tests.sql: 10), and that 10 and
# the intake setup script can be re-run.
#
#   supabase/tests/run.sh            # fresh container, run everything, remove it
#   KEEP=1 supabase/tests/run.sh     # leave the container running for poking around
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
sql="$here/../sql"
name="leadmate-sqltest-$$"

docker run -d --rm --name "$name" -e POSTGRES_PASSWORD=postgres postgres:16-alpine >/dev/null
cleanup() { [[ "${KEEP:-}" == 1 ]] && echo "container: $name" || docker rm -f "$name" >/dev/null; }
trap cleanup EXIT

for _ in $(seq 1 60); do
  docker exec "$name" pg_isready -U postgres -q 2>/dev/null && break
  sleep 0.5
done
sleep 1

run() {
  echo "── $1"
  docker exec -i "$name" psql -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 --pset pager=off <"$1"
}

run "$here/00_supabase_stub.sql"
for f in 01-create-tables 02-create-triggers 03-create-views 04-enable-rls \
         06-whatsapp-tables 07-whatsapp-triggers 08-whatsapp-rls; do
  run "$sql/baseline/$f.sql"
done
run "$sql/09_production_rewrite.sql"
run "$sql/10_whatsapp_templates_campaigns.sql"
run "$here/10_tests.sql"
run "$sql/10_whatsapp_templates_campaigns.sql"   # safe to re-run
run "$here/11_whatsapp_tests.sql"
run "$sql/tools/setup_form_intake.sql"             # for the org "MedCortico" made by 11
run "$sql/tools/setup_form_intake.sql"             # safe to re-run
run "$here/12_setup_checks.sql"
echo "All SQL tests passed."
