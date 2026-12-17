-- INSA · Fase 0 · Vales de producción, entregas de mercadería y fotos de comprobantes
-- Sigue sin tocar nada fuera del esquema insa, salvo el bucket de Storage "insa" (nuevo y propio).

-- ─────────────────────────── Vales de producción (FA-02, FA-03, FA-08) ───────────────────────────
-- Un vale registra, contra una orden: el material que salió de planta (planchas, perfiles, consumibles),
-- las horas de taller y las piezas que quedaron terminadas. Imputa acero y fabricación a la obra.
create sequence insa.vale_numero_seq start 1;

create table insa.vales_produccion (
  id bigint generated always as identity primary key,
  numero int not null unique default nextval('insa.vale_numero_seq'),
  fecha date not null default current_date,
  orden_id bigint not null references insa.ordenes (id),
  responsable text,
  horas_taller numeric(8,1) not null default 0 check (horas_taller >= 0),
  costo_hora_taller numeric(12,2) not null default 0 check (costo_hora_taller >= 0),
  observaciones text,
  anulado boolean not null default false,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now()
);

create table insa.vale_materiales (
  id bigint generated always as identity primary key,
  vale_id bigint not null references insa.vales_produccion (id) on delete cascade,
  descripcion text not null,             -- "Plancha 12,7 mm F-24", "Electrodos 7018"
  cantidad numeric(12,2) not null check (cantidad > 0),
  unidad text not null default 'kg',
  kg numeric(12,1) not null default 0 check (kg >= 0),
  costo_unitario numeric(14,2) not null default 0 check (costo_unitario >= 0),  -- por unidad
  es_acero boolean not null default true  -- acero va al rubro acero; consumibles a fabricación
);

alter table insa.piezas add column vale_id bigint references insa.vales_produccion (id);

insert into insa.parametros (clave, valor, descripcion) values
  ('costo_hora_taller', 0, 'Costo hora de taller con cargas ($/h). Se propone al cargar un vale de producción')
on conflict (clave) do nothing;

create trigger vales_audit after insert or update or delete on insa.vales_produccion
  for each row execute function insa.auditar();
create trigger vale_mat_audit after insert or update or delete on insa.vale_materiales
  for each row execute function insa.auditar();

create or replace view insa.v_vales with (security_invoker = true) as
select v.*, o.numero as orden_numero, o.descripcion as orden_descripcion, o.obra_id, ob.codigo as obra_codigo,
       coalesce((select sum(kg) from insa.vale_materiales m where m.vale_id = v.id and m.es_acero), 0) as kg_acero,
       coalesce((select sum(cantidad * costo_unitario) from insa.vale_materiales m where m.vale_id = v.id and m.es_acero), 0) as costo_acero,
       coalesce((select sum(cantidad * costo_unitario) from insa.vale_materiales m where m.vale_id = v.id and not m.es_acero), 0) as costo_consumibles,
       round(v.horas_taller * v.costo_hora_taller, 2) as costo_mano_obra,
       (select count(*) from insa.piezas p where p.vale_id = v.id) as piezas,
       coalesce((select sum(coalesce(kg_reales, kg_teoricos)) from insa.piezas p where p.vale_id = v.id), 0) as kg_piezas
from insa.vales_produccion v
join insa.ordenes o on o.id = v.orden_id
join insa.obras ob on ob.id = o.obra_id;

-- ─────────────────────────── Entregas de mercadería ───────────────────────────
-- El remito interno es también la entrega de mercadería: a la obra o a una persona
-- (líder, capataz, chofer) que firma la recepción.
alter table insa.remitos add column destinatario text;

-- ─────────────────────────── Fotos de comprobantes ───────────────────────────
alter table insa.caja_movimientos add column foto text;   -- ruta en el bucket "insa"
alter table insa.costos_obra add column foto text;
alter table insa.partes add column fotos text[] not null default '{}';

-- ─────────────────────────── Costos reales: suma los vales ───────────────────────────
create or replace view insa.v_costos_reales with (security_invoker = true) as
with base as (
  select obra_id, fecha, 'montaje'::insa.rubro_costo as rubro, 'Parte diario' as origen,
         'Mano de obra en obra (' || presentes || ' presentes)' as descripcion,
         costo_mo - costo_perdidas as monto_ars
    from insa.v_parte_costos where costo_mo > 0
  union all
  select obra_id, fecha, 'improductivo', 'Parte diario',
         'Horas improductivas (' || hh_perdidas || ' HH)', costo_perdidas
    from insa.v_parte_costos where costo_perdidas > 0
  union all
  select m.obra_id, m.fecha, 'gastos_obra', 'Rendición',
         coalesce(m.rubro, 'Gasto') || ': ' || coalesce(m.descripcion, '') || ' (' || e.nombre || ')', m.monto
    from insa.caja_movimientos m
    join insa.cajas c on c.id = m.caja_id
    join insa.empleados e on e.id = c.empleado_id
   where m.tipo = 'gasto' and m.estado = 'aprobado'
  union all
  select obra_id, fecha, 'fletes', 'Guía de transporte',
         'Guía N° ' || numero || coalesce(' · ' || patente, ' · flete contratado'), costo_viaje
    from insa.v_guias where costo_viaje > 0
  union all
  select obra_id, fecha, rubro, 'Carga manual', descripcion, insa.a_ars(monto, moneda, tc, fecha)
    from insa.costos_obra where not anulado
  union all
  select obra_id, fecha, 'acero', 'Vale de producción',
         'Vale N° ' || numero || ' · ' || orden_numero || ' · ' || kg_acero || ' kg', costo_acero
    from insa.v_vales where not anulado and costo_acero > 0
  union all
  select obra_id, fecha, 'fabricacion', 'Vale de producción',
         'Vale N° ' || numero || ' · ' || orden_numero || ' · ' || horas_taller || ' h taller y consumibles',
         costo_mano_obra + costo_consumibles
    from insa.v_vales where not anulado and costo_mano_obra + costo_consumibles > 0
)
select b.*, round(b.monto_ars / nullif(insa.tc_a_fecha(b.fecha), 0), 2) as monto_usd
from base b;

-- ─────────────────────────── Permisos ───────────────────────────
alter table insa.vales_produccion enable row level security;
alter table insa.vale_materiales enable row level security;
create policy demo_autenticados on insa.vales_produccion for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario());
create policy demo_autenticados on insa.vale_materiales for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario());
grant select, insert, update, delete on insa.vales_produccion, insa.vale_materiales to authenticated;
grant usage on sequence insa.vale_numero_seq to authenticated;
grant select on insa.v_vales, insa.v_costos_reales to authenticated;

-- Bucket privado "insa" para fotos de comprobantes, partes y montaje. Solo usuarios de INSA.
insert into storage.buckets (id, name, public) values ('insa', 'insa', false) on conflict (id) do nothing;
create policy insa_fotos_lectura on storage.objects for select to authenticated
  using (bucket_id = 'insa' and insa.es_usuario());
create policy insa_fotos_carga on storage.objects for insert to authenticated
  with check (bucket_id = 'insa' and insa.es_usuario());
