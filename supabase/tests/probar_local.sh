#!/bin/sh
# Prueba migraciones + datos de demo en un Postgres local (sin Supabase), con un stub mínimo de auth.
# Uso: PGHOST=localhost PGUSER=postgres PGPASSWORD=... sh supabase/tests/probar_local.sh
set -e
cd "$(dirname "$0")/.."
psql -q -c "drop database if exists insa_test" -c "create database insa_test"
for f in tests/stub_supabase.sql migrations/*.sql seed.sql tests/verificaciones.sql tests/verificaciones_comprobantes.sql; do
  psql -d insa_test -v ON_ERROR_STOP=1 -q -f "$f"
done
echo "OK: esquema, datos y verificaciones"
