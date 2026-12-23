-- ===== migrations/20261223000008_fase0_impresiones.sql =====
-- INSA · Fase 0 · Control de impresiones: la primera copia de cada comprobante es ORIGINAL, las siguientes DUPLICADO.
-- Ver la hoja en pantalla no cuenta. Cuenta cuando se aprieta "Imprimir" en el sistema. Si el navegador no llegó
-- a imprimir (se canceló, se trabó la impresora), quien imprimió puede anular ese registro en los 15 minutos siguientes;
-- queda anulado, no borrado, para auditoría.

create table insa.impresiones (
  id bigint generated always as identity primary key,
  documento text not null check (documento in ('parte', 'caja', 'vale', 'remito', 'guia', 'oc', 'recepcion', 'stock')),
  documento_id bigint not null,
  copia int not null,
  impreso_por uuid references insa.perfiles (id) default auth.uid(),
  impreso_en timestamptz not null default now(),
  anulada boolean not null default false,
  anulada_en timestamptz
);
create index on insa.impresiones (documento, documento_id);

-- Registra una impresión y devuelve el número de copia (1 = ORIGINAL)
create or replace function insa.registrar_impresion(p_documento text, p_id bigint) returns int language plpgsql as $$
declare n int;
begin
  perform pg_advisory_xact_lock(hashtext(p_documento), p_id::int);
  select coalesce(max(copia), 0) + 1 into n from insa.impresiones where documento = p_documento and documento_id = p_id and not anulada;
  insert into insa.impresiones (documento, documento_id, copia) values (p_documento, p_id, n);
  return n;
end $$;

-- Anula la última impresión propia si no salió (solo dentro de los 15 minutos)
create or replace function insa.anular_impresion(p_documento text, p_id bigint) returns void language plpgsql as $$
declare v insa.impresiones;
begin
  select * into v from insa.impresiones
   where documento = p_documento and documento_id = p_id and not anulada order by copia desc limit 1;
  if v.id is null then raise exception 'No hay impresión para anular'; end if;
  if v.impreso_por is distinct from auth.uid() then raise exception 'Solo quien imprimió puede anular la impresión'; end if;
  if v.impreso_en < now() - interval '15 minutes' then raise exception 'Pasaron más de 15 minutos: la copia queda registrada'; end if;
  update insa.impresiones set anulada = true, anulada_en = now() where id = v.id;
end $$;

-- Historial de impresiones de un documento, con el nombre de quien imprimió
create or replace view insa.v_impresiones with (security_invoker = true) as
select i.*, p.nombre as impreso_por_nombre from insa.impresiones i left join insa.perfiles p on p.id = i.impreso_por;

alter table insa.impresiones enable row level security;
create policy demo_lectura on insa.impresiones for select to authenticated using (insa.es_usuario());
-- Altas y anulaciones solo por las funciones (que corren con los permisos del usuario): se permite insertar y marcar anulada
create policy demo_alta on insa.impresiones for insert to authenticated with check (insa.es_usuario() and impreso_por = auth.uid());
create policy demo_anula on insa.impresiones for update to authenticated using (insa.es_usuario() and impreso_por = auth.uid());
grant select, insert, update on insa.impresiones to authenticated;
grant select on insa.v_impresiones to authenticated;
grant execute on function insa.registrar_impresion(text, bigint), insa.anular_impresion(text, bigint) to authenticated;
create trigger impresiones_audit after insert or update on insa.impresiones for each row execute function insa.auditar();

