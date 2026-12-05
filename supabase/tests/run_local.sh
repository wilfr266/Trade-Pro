#!/usr/bin/env bash
# Rejoue toutes les migrations puis les tests SQL sur une base PostgreSQL
# LOCALE et JETABLE. Ne vise jamais un projet Supabase distant.
#
# Usage : PGHOST=localhost PGPORT=55432 PGUSER=tester supabase/tests/run_local.sh
# Variables : PSQL (chemin de psql), TEST_DB (défaut : gestion_stock_test).
set -euo pipefail

HOST="${PGHOST:-localhost}"
case "$HOST" in
  localhost|127.0.0.1|::1) ;;
  *) echo "Refus : PGHOST doit être local (reçu : $HOST)." >&2; exit 2 ;;
esac

PSQL="${PSQL:-psql}"
DB="${TEST_DB:-gestion_stock_test}"
case "$DB" in
  *test*) ;;
  *) echo "Refus : le nom de base doit contenir 'test' (reçu : $DB)." >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
run() { "$PSQL" -h "$HOST" -X -q -v ON_ERROR_STOP=1 "$@"; }

# Restes d'une exécution interrompue : les slots de la base de test et le rôle
# powersync_role sont globaux au serveur et survivraient à la base supprimée.
run -d postgres -c "select pg_drop_replication_slot(slot_name) from pg_replication_slots where database = '$DB' and not active" >/dev/null
run -d postgres -c "drop database if exists $DB" -c "create database $DB"
run -d postgres -c "drop role if exists powersync_role"
run -d "$DB" -f "$ROOT/supabase/tests/00_supabase_stub.sql"
for migration in "$ROOT"/supabase/migrations/*.sql; do
  echo "migration: $(basename "$migration")"
  run -d "$DB" -f "$migration"
done
# Requêtes des Sync Streams, rendues depuis le YAML déployé (test 40).
# Fichier temporaire (chemin sans espace, requis par \i dans psql).
STREAMS="$(mktemp "${TMPDIR:-/tmp}/powersync_streams.XXXXXX.sql")"
STREAMS_FILE="$STREAMS"
trap 'rm -f -- "$STREAMS_FILE"' EXIT
YAML="$ROOT/powersync/sync-streams.yaml"
RENDER="$ROOT/supabase/tests/render_streams.py"
# Sous Windows (Git Bash), Python et psql attendent des chemins C:/...
if command -v cygpath >/dev/null 2>&1; then
  STREAMS="$(cygpath -m "$STREAMS")"; YAML="$(cygpath -m "$YAML")"; RENDER="$(cygpath -m "$RENDER")"
fi
"${PYTHON:-python}" "$RENDER" "$YAML" "$STREAMS"

for test_file in "$ROOT"/supabase/tests/[1-9]*_test.sql; do
  echo "test: $(basename "$test_file")"
  run -d "$DB" -v streams_file="$STREAMS" -f "$test_file"
done
echo "Tous les tests SQL sont passés."
