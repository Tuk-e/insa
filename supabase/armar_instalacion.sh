#!/bin/sh
# Une migraciones y datos de demo en un solo archivo para pegar en el SQL Editor de Supabase.
cd "$(dirname "$0")"
{ for f in migrations/*.sql; do echo "-- ===== $f ====="; cat "$f"; echo; done; echo "-- ===== seed.sql ====="; cat seed.sql; } > instalacion_completa.sql
echo "Generado supabase/instalacion_completa.sql"
# Actualización para una base que ya tiene las migraciones 1 a 3: migraciones 4 en adelante + datos de demo
{ for f in migrations/2026121700000[4-9]_*.sql migrations/2026122[1-9]*_*.sql; do echo "-- ===== $f ====="; cat "$f"; echo; done; echo "-- ===== seed.sql ====="; cat seed.sql; } > actualizacion_desde_v1.sql
echo "Generado supabase/actualizacion_desde_v1.sql"
# Actualización para una base que ya tiene las migraciones 1 a 5: compras + datos de demo
{ for f in migrations/2026121700000[6-9]_*.sql migrations/2026122[1-9]*_*.sql; do echo "-- ===== $f ====="; cat "$f"; echo; done; echo "-- ===== seed.sql ====="; cat seed.sql; } > actualizacion_compras.sql
echo "Generado supabase/actualizacion_compras.sql"
# Actualización para una base que ya tiene las migraciones 1 a 6: solo reglas de comprobantes, NO recarga datos
{ for f in migrations/202612*_fase0_comprobantes.sql; do echo "-- ===== $f ====="; cat "$f"; echo; done; } > actualizacion_comprobantes.sql
echo "Generado supabase/actualizacion_comprobantes.sql"
# Actualización para una base que ya tiene las migraciones 1 a 7: control de copias ORIGINAL / DUPLICADO, NO recarga datos
{ for f in migrations/202612*_fase0_impresiones.sql; do echo "-- ===== $f ====="; cat "$f"; echo; done; } > actualizacion_impresiones.sql
echo "Generado supabase/actualizacion_impresiones.sql"
