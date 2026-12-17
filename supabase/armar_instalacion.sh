#!/bin/sh
# Une migraciones y datos de demo en un solo archivo para pegar en el SQL Editor de Supabase.
cd "$(dirname "$0")"
{ for f in migrations/*.sql; do echo "-- ===== $f ====="; cat "$f"; echo; done; echo "-- ===== seed.sql ====="; cat seed.sql; } > instalacion_completa.sql
echo "Generado supabase/instalacion_completa.sql"
