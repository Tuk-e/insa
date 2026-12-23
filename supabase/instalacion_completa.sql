-- ===== migrations/20261217000001_fase0_esquema.sql =====
-- INSA · Fase 0 · Esquema base
-- Obras con presupuesto ARS/USD, parte diario con días perdidos, caja chica y rendiciones,
-- remitos internos y guías de transporte, órdenes con los estados de la planilla de INSA,
-- y vistas de costo y avance por obra. Todo importe se guarda en su moneda original con el
-- tipo de cambio del día; las vistas convierten a ARS.

set check_function_bodies = off;

-- Todo vive en el esquema propio "insa": no se crea, modifica ni borra nada fuera de él
-- (el proyecto Supabase aloja otro sistema en "public").
create schema if not exists insa;
grant usage on schema insa to authenticated;

-- ─────────────────────────── Tipos ───────────────────────────
create type insa.rol_usuario as enum
  ('direccion', 'administracion', 'gerente_proyectos', 'supervisor', 'coordinacion', 'tecnica', 'taller');
create type insa.moneda as enum ('ARS', 'USD');
create type insa.estado_obra as enum ('cotizacion', 'adjudicada', 'en_curso', 'terminada', 'cerrada');
create type insa.rubro_costo as enum
  ('acero', 'fabricacion', 'montaje', 'fundaciones', 'cerramientos', 'fletes', 'gastos_obra', 'improductivo', 'indirectos', 'otros');
create type insa.convenio as enum ('UOM', 'UOCRA');
create type insa.estado_parte as enum ('borrador', 'cerrado');
create type insa.causa_perdida as enum
  ('clima', 'falta_material', 'falta_equipo', 'cliente', 'plano_documentacion', 'seguridad', 'otros');
create type insa.responsable_perdida as enum ('insa', 'cliente', 'externo');
create type insa.tipo_mov_caja as enum ('entrega', 'gasto', 'devolucion');
create type insa.estado_gasto as enum ('pendiente', 'aprobado', 'rechazado');
create type insa.estado_orden as enum
  ('pendiente_aprobacion', 'aprobado', 'programado', 'en_fabricacion', 'en_control', 'terminado', 'entregado_montaje', 'bloqueado');
create type insa.area_orden as enum ('tecnica', 'taller', 'montaje', 'coordinacion');
create type insa.tipo_remito as enum ('interno', 'cliente');
create type insa.estado_remito as enum ('emitido', 'en_viaje', 'recibido', 'anulado');
create type insa.tipo_deposito as enum ('central', 'planta', 'obra', 'persona');

-- ─────────────────────────── Utilidades ───────────────────────────
-- CUIT válido por dígito verificador (NF-08)
create or replace function insa.cuit_valido(p text) returns boolean
language plpgsql immutable as $$
declare
  d text := regexp_replace(coalesce(p, ''), '\D', '', 'g');
  w int[] := array[5,4,3,2,7,6,5,4,3,2];
  s int := 0; r int; v int;
begin
  if length(d) <> 11 then return false; end if;
  for i in 1..10 loop s := s + substr(d, i, 1)::int * w[i]; end loop;
  r := 11 - (s % 11);
  v := case when r = 11 then 0 when r = 10 then 9 else r end;
  return v = substr(d, 11, 1)::int;
end $$;

create or replace function insa.set_actualizado() returns trigger language plpgsql as $$
begin new.actualizado_en := now(); return new; end $$;

-- ─────────────────────────── Empresa y usuarios ───────────────────────────
create table insa.empresa (
  id int primary key default 1 check (id = 1),
  razon_social text not null,
  cuit text not null check (insa.cuit_valido(cuit)),
  domicilio text not null,
  localidad text not null
);

create table insa.perfiles (
  id uuid primary key references auth.users (id) on delete cascade,
  nombre text not null,
  roles insa.rol_usuario[] not null default '{}',
  activo boolean not null default true,
  creado_en timestamptz not null default now()
);

-- Parámetros editables por Administración (cargas sociales, etc.)
create table insa.parametros (
  clave text primary key,
  valor numeric not null,
  descripcion text not null
);

-- Tipo de cambio por fecha (BNA vendedor u otra referencia que defina Administración)
create table insa.tipos_cambio (
  fecha date primary key,
  usd_ars numeric(14,4) not null check (usd_ars > 0),
  fuente text not null default 'BNA vendedor'
);

-- Tipo de cambio vigente a una fecha: el último cargado hasta esa fecha
create or replace function insa.tc_a_fecha(p_fecha date) returns numeric
language sql stable as $$
  select usd_ars from insa.tipos_cambio where fecha <= p_fecha order by fecha desc limit 1
$$;

create or replace function insa.a_ars(p_monto numeric, p_moneda insa.moneda, p_tc numeric, p_fecha date)
returns numeric language sql stable as $$
  select case when p_moneda = 'ARS' then p_monto
              else p_monto * coalesce(p_tc, insa.tc_a_fecha(p_fecha)) end
$$;

-- ─────────────────────────── Obras ───────────────────────────
create table insa.clientes (
  id bigint generated always as identity primary key,
  razon_social text not null unique,
  cuit text check (cuit is null or insa.cuit_valido(cuit)),
  contacto text
);

create table insa.obras (
  id bigint generated always as identity primary key,
  codigo text not null unique,
  nombre text not null,
  cliente_id bigint not null references insa.clientes (id),
  localidad text not null,
  provincia text not null,
  km_desde_planta numeric(8,1),
  requiere_cot boolean not null default true,  -- COT exigido por la provincia de destino (p. ej. ARBA)
  estado insa.estado_obra not null default 'cotizacion',
  moneda_contrato insa.moneda not null default 'USD',
  monto_contrato numeric(16,2),
  tc_contrato numeric(14,4),  -- contratos en pesos: TC de referencia para medir en USD
  kg_previstos numeric(12,1),
  m2_cubiertos numeric(10,1),
  fecha_inicio date,
  fecha_fin_prevista date,
  responsable_id uuid references insa.perfiles (id),
  notas text,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  check (fecha_fin_prevista is null or fecha_inicio is null or fecha_fin_prevista >= fecha_inicio)
);
create trigger obras_upd before update on insa.obras for each row execute function insa.set_actualizado();

-- Presupuesto base por rubro (OB-02); cada línea en su moneda
create table insa.presupuesto_items (
  id bigint generated always as identity primary key,
  obra_id bigint not null references insa.obras (id) on delete cascade,
  rubro insa.rubro_costo not null,
  descripcion text,
  moneda insa.moneda not null default 'ARS',
  monto numeric(16,2) not null check (monto >= 0),
  tc numeric(14,4),
  fecha date not null default current_date,
  check (moneda = 'ARS' or tc is not null)
);
create index on insa.presupuesto_items (obra_id);

-- Etapas del plan con peso y avance (PL-01, PL-02)
create table insa.obra_etapas (
  id bigint generated always as identity primary key,
  obra_id bigint not null references insa.obras (id) on delete cascade,
  orden int not null,
  etapa text not null,
  peso numeric(5,2) not null check (peso > 0),
  fecha_inicio_plan date not null,
  fecha_fin_plan date not null check (fecha_fin_plan >= fecha_inicio_plan),
  avance_real numeric(5,2) not null default 0 check (avance_real between 0 and 100),
  unique (obra_id, orden)
);

-- Costos operativos cargados a mano (OB-05): grúa, ensayos, alquileres, compras directas
create table insa.costos_obra (
  id bigint generated always as identity primary key,
  obra_id bigint not null references insa.obras (id),
  fecha date not null,
  rubro insa.rubro_costo not null,
  descripcion text not null,
  proveedor text,
  comprobante text,
  moneda insa.moneda not null default 'ARS',
  monto numeric(16,2) not null check (monto > 0),
  tc numeric(14,4),
  anulado boolean not null default false,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now()
);
create index on insa.costos_obra (obra_id);

-- ─────────────────────────── Personal y parte diario ───────────────────────────
create table insa.empleados (
  id bigint generated always as identity primary key,
  legajo text not null unique,
  nombre text not null,
  convenio insa.convenio not null,
  categoria text not null,
  valor_hora numeric(12,2) not null check (valor_hora > 0),
  lider_cuadrilla boolean not null default false,
  obra_id bigint references insa.obras (id),
  activo boolean not null default true
);

create table insa.partes (
  id bigint generated always as identity primary key,
  obra_id bigint not null references insa.obras (id),
  fecha date not null,
  clima text,
  tareas text,
  kg_montados numeric(10,1) not null default 0 check (kg_montados >= 0),
  novedades text,
  estado insa.estado_parte not null default 'borrador',
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  cargado_en timestamptz not null default now(),
  cerrado_por uuid references insa.perfiles (id),
  cerrado_en timestamptz,
  unique (obra_id, fecha),
  -- Regla de control: quien carga no aprueba
  constraint quien_carga_no_cierra check (cerrado_por is null or cerrado_por is distinct from cargado_por)
);

create table insa.parte_lineas (
  id bigint generated always as identity primary key,
  parte_id bigint not null references insa.partes (id) on delete cascade,
  empleado_id bigint not null references insa.empleados (id),
  horas_normales numeric(4,1) not null default 9 check (horas_normales between 0 and 24),
  horas_extra numeric(4,1) not null default 0 check (horas_extra between 0 and 24),
  tarea text,
  unique (parte_id, empleado_id)
);

-- Horas-hombre improductivas por causa y responsable (PL-06, PL-07)
create table insa.parte_perdidas (
  id bigint generated always as identity primary key,
  parte_id bigint not null references insa.partes (id) on delete cascade,
  causa insa.causa_perdida not null,
  responsable insa.responsable_perdida not null,
  horas_hombre numeric(6,1) not null check (horas_hombre > 0),
  descripcion text
);

-- Un parte cerrado no se edita (PE-04)
create or replace function insa.bloquear_parte_cerrado() returns trigger language plpgsql as $$
declare v_estado insa.estado_parte; v_parte bigint;
begin
  if tg_table_name = 'partes' then
    if old.estado = 'cerrado' then
      raise exception 'El parte del % ya está cerrado; no se puede modificar', old.fecha;
    end if;
    return coalesce(new, old);
  end if;
  v_parte := coalesce(new.parte_id, old.parte_id);
  select estado into v_estado from insa.partes where id = v_parte;
  if v_estado = 'cerrado' then
    raise exception 'El parte está cerrado; no se puede modificar';
  end if;
  return coalesce(new, old);
end $$;
create trigger partes_bloqueo before update or delete on insa.partes
  for each row execute function insa.bloquear_parte_cerrado();
create trigger lineas_bloqueo before insert or update or delete on insa.parte_lineas
  for each row execute function insa.bloquear_parte_cerrado();
create trigger perdidas_bloqueo before insert or update or delete on insa.parte_perdidas
  for each row execute function insa.bloquear_parte_cerrado();

-- Cerrar un parte (lo hace otra persona distinta de quien lo cargó)
create or replace function insa.cerrar_parte(p_parte bigint) returns void
language plpgsql security invoker as $$
begin
  update insa.partes set estado = 'cerrado', cerrado_por = auth.uid(), cerrado_en = now()
   where id = p_parte and estado = 'borrador';
end $$;

-- El trigger de bloqueo mira OLD.estado: la transición borrador→cerrado pasa; después no se edita más.

-- ─────────────────────────── Caja chica y rendiciones ───────────────────────────
create table insa.cajas (
  id bigint generated always as identity primary key,
  empleado_id bigint not null unique references insa.empleados (id),
  fondo_fijo numeric(14,2) not null check (fondo_fijo > 0),
  activa boolean not null default true
);

create table insa.caja_movimientos (
  id bigint generated always as identity primary key,
  caja_id bigint not null references insa.cajas (id),
  tipo insa.tipo_mov_caja not null,
  fecha date not null,
  monto numeric(14,2) not null check (monto > 0),
  obra_id bigint references insa.obras (id),
  rubro text,
  descripcion text,
  comprobante text,
  estado insa.estado_gasto not null default 'pendiente',
  motivo_rechazo text,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  cargado_en timestamptz not null default now(),
  revisado_por uuid references insa.perfiles (id),
  revisado_en timestamptz,
  check (tipo <> 'gasto' or obra_id is not null),
  constraint rechazo_con_motivo check (estado <> 'rechazado' or coalesce(motivo_rechazo, '') <> ''),
  constraint quien_carga_no_aprueba check (revisado_por is null or revisado_por is distinct from cargado_por)
);
create index on insa.caja_movimientos (caja_id);

-- Las entregas y devoluciones las carga Administración y quedan aprobadas al cargarse
create or replace function insa.caja_mov_defaults() returns trigger language plpgsql as $$
begin
  if new.tipo in ('entrega', 'devolucion') then new.estado := 'aprobado'; end if;
  return new;
end $$;
create trigger caja_mov_def before insert on insa.caja_movimientos
  for each row execute function insa.caja_mov_defaults();

-- ─────────────────────────── Órdenes (estados de la planilla) ───────────────────────────
create table insa.ordenes (
  id bigint generated always as identity primary key,
  numero text not null unique,
  obra_id bigint not null references insa.obras (id),
  descripcion text not null,
  area insa.area_orden not null default 'taller',
  estado insa.estado_orden not null default 'pendiente_aprobacion',
  kg_estimados numeric(10,1),
  fecha_compromiso date,
  motivo_bloqueo text,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now(),
  check (estado <> 'bloqueado' or coalesce(motivo_bloqueo, '') <> '')
);
create trigger ordenes_upd before update on insa.ordenes for each row execute function insa.set_actualizado();

create table insa.orden_historial (
  id bigint generated always as identity primary key,
  orden_id bigint not null references insa.ordenes (id) on delete cascade,
  estado_anterior insa.estado_orden,
  estado_nuevo insa.estado_orden not null,
  usuario uuid default auth.uid(),
  fecha timestamptz not null default now()
);
create or replace function insa.historial_orden() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' or new.estado is distinct from old.estado then
    insert into insa.orden_historial (orden_id, estado_anterior, estado_nuevo)
    values (new.id, case when tg_op = 'UPDATE' then old.estado end, new.estado);
  end if;
  return new;
end $$;
create trigger ordenes_hist after insert or update on insa.ordenes
  for each row execute function insa.historial_orden();

-- ─────────────────────────── Depósitos, remitos y guías ───────────────────────────
create table insa.depositos (
  id bigint generated always as identity primary key,
  nombre text not null unique,
  tipo insa.tipo_deposito not null,
  obra_id bigint references insa.obras (id),
  check (tipo <> 'obra' or obra_id is not null)
);

create sequence insa.remito_numero_seq start 1;

create table insa.remitos (
  id bigint generated always as identity primary key,
  numero int not null unique default nextval('insa.remito_numero_seq'),
  tipo insa.tipo_remito not null default 'interno',
  fecha date not null default current_date,
  origen_id bigint not null references insa.depositos (id),
  obra_id bigint not null references insa.obras (id),
  orden_id bigint references insa.ordenes (id),
  estado insa.estado_remito not null default 'emitido',
  nro_remito_legal text,
  nro_cot text,
  recibido_por text,
  fecha_recepcion date,
  observaciones text,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now()
);

create table insa.remito_items (
  id bigint generated always as identity primary key,
  remito_id bigint not null references insa.remitos (id) on delete cascade,
  marca text,
  descripcion text not null,
  cantidad numeric(12,2) not null check (cantidad > 0),
  unidad text not null default 'u',
  kg numeric(12,1) not null default 0 check (kg >= 0)
);

-- Vehículos propios con parámetros del costo estándar (Administración los actualiza cada mes)
create table insa.vehiculos (
  id bigint generated always as identity primary key,
  patente text not null unique,
  descripcion text not null,
  capacidad_kg numeric(10,0) not null,
  costo_fijo_mensual numeric(14,2) not null default 0,  -- seguro + mantenimiento + cubiertas + amortización
  km_mensuales numeric(10,0) not null default 1 check (km_mensuales > 0),
  consumo_l_100km numeric(6,2) not null default 0,
  precio_combustible numeric(10,2) not null default 0,
  activo boolean not null default true
);

-- Costo estándar por km de un vehículo propio (sin chofer ni peajes)
create or replace function insa.costo_km_vehiculo(v insa.vehiculos) returns numeric
language sql stable as $$
  select round(v.costo_fijo_mensual / v.km_mensuales + v.consumo_l_100km * v.precio_combustible / 100, 2)
$$;

create sequence insa.guia_numero_seq start 1;

create table insa.guias (
  id bigint generated always as identity primary key,
  numero int not null unique default nextval('insa.guia_numero_seq'),
  fecha date not null default current_date,
  obra_id bigint not null references insa.obras (id),
  flete_contratado boolean not null default false,
  vehiculo_id bigint references insa.vehiculos (id),
  chofer text,
  transportista text,
  origen text not null default 'Planta Gualeguaychú',
  km_ida_vuelta numeric(8,1) not null default 0 check (km_ida_vuelta >= 0),
  dias_chofer numeric(4,1) not null default 1 check (dias_chofer >= 0),
  costo_chofer_dia numeric(12,2) not null default 0,
  peajes numeric(12,2) not null default 0,
  costo_flete_factura numeric(14,2),
  observaciones text,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now(),
  check (flete_contratado or vehiculo_id is not null),
  check (not flete_contratado or costo_flete_factura is not null)
);

create table insa.guia_remitos (
  guia_id bigint not null references insa.guias (id) on delete cascade,
  remito_id bigint not null unique references insa.remitos (id),
  primary key (guia_id, remito_id)
);

-- Un remito solo puede viajar en una guía de su misma obra
create or replace function insa.validar_guia_remito() returns trigger language plpgsql as $$
begin
  if (select obra_id from insa.guias where id = new.guia_id)
     is distinct from (select obra_id from insa.remitos where id = new.remito_id) then
    raise exception 'El remito pertenece a otra obra que la guía';
  end if;
  update insa.remitos set estado = 'en_viaje' where id = new.remito_id and estado = 'emitido';
  return new;
end $$;
create trigger guia_remito_val before insert on insa.guia_remitos
  for each row execute function insa.validar_guia_remito();

-- ─────────────────────────── Auditoría (NF-04) ───────────────────────────
create table insa.auditoria (
  id bigint generated always as identity primary key,
  tabla text not null,
  registro_id text,
  accion text not null,
  usuario uuid,
  fecha timestamptz not null default now(),
  antes jsonb,
  despues jsonb
);

create or replace function insa.auditar() returns trigger language plpgsql security definer
set search_path = insa as $$
begin
  insert into insa.auditoria (tabla, registro_id, accion, usuario, antes, despues)
  values (tg_table_name,
          coalesce((to_jsonb(new) ->> 'id'), (to_jsonb(old) ->> 'id')),
          tg_op, auth.uid(),
          case when tg_op <> 'INSERT' then to_jsonb(old) end,
          case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return coalesce(new, old);
end $$;

do $$
declare t text;
begin
  foreach t in array array['obras','presupuesto_items','costos_obra','partes','parte_lineas','parte_perdidas',
                           'caja_movimientos','remitos','remito_items','guias','ordenes','empleados','vehiculos','parametros']
  loop
    execute format('create trigger %I_audit after insert or update or delete on insa.%I for each row execute function insa.auditar()', t, t);
  end loop;
end $$;

-- ===== migrations/20261217000002_fase0_vistas_y_permisos.sql =====
-- INSA · Fase 0 · Vistas de costo, avance, caja chica, remitos y guías + permisos (RLS)

-- ─────────────────────────── Costo de mano de obra por parte ───────────────────────────
-- Costo hora efectivo = valor hora × (1 + cargas sociales) × (1 + fondo de cese si UOCRA).
-- Horas extra con recargo configurable. Las horas improductivas se valúan al costo hora
-- promedio del parte y se separan del rubro montaje (PL-08): no se cuentan dos veces.
create or replace view insa.v_parte_costos with (security_invoker = true) as
with p as (
  select
    (select valor from insa.parametros where clave = 'cargas_sociales_pct') / 100 as cargas,
    (select valor from insa.parametros where clave = 'fondo_cese_uocra_pct') / 100 as cese,
    (select valor from insa.parametros where clave = 'recargo_hora_extra_pct') / 100 as extra
),
lineas as (
  select l.parte_id,
         sum(l.horas_normales + l.horas_extra) as horas,
         count(*) as presentes,
         sum((l.horas_normales + l.horas_extra * (1 + p.extra)) * e.valor_hora * (1 + p.cargas)
             * case when e.convenio = 'UOCRA' then 1 + p.cese else 1 end) as costo_mo
  from insa.parte_lineas l
  join insa.empleados e on e.id = l.empleado_id
  cross join p
  group by l.parte_id
),
perd as (
  select parte_id,
         sum(horas_hombre) as hh_perdidas,
         sum(horas_hombre) filter (where responsable = 'cliente') as hh_perdidas_cliente
  from insa.parte_perdidas group by parte_id
)
select pa.id as parte_id, pa.obra_id, pa.fecha, pa.estado, pa.kg_montados,
       coalesce(l.presentes, 0) as presentes,
       coalesce(l.horas, 0) as hh_trabajadas,
       coalesce(l.costo_mo, 0) as costo_mo,
       least(coalesce(pe.hh_perdidas, 0), coalesce(l.horas, 0)) as hh_perdidas,
       coalesce(pe.hh_perdidas_cliente, 0) as hh_perdidas_cliente,
       case when coalesce(l.horas, 0) > 0
            then round(l.costo_mo / l.horas * least(coalesce(pe.hh_perdidas, 0), l.horas), 2)
            else 0 end as costo_perdidas
from insa.partes pa
left join lineas l on l.parte_id = pa.id
left join perd pe on pe.parte_id = pa.id;

-- ─────────────────────────── Costo de viaje por guía ───────────────────────────
create or replace view insa.v_guias with (security_invoker = true) as
select g.*,
       o.codigo as obra_codigo, o.nombre as obra_nombre,
       v.patente, v.descripcion as vehiculo,
       case when g.flete_contratado then null else insa.costo_km_vehiculo(v) end as costo_km,
       case when g.flete_contratado then g.costo_flete_factura
            else round(g.km_ida_vuelta * insa.costo_km_vehiculo(v)
                       + g.dias_chofer * g.costo_chofer_dia + g.peajes, 2) end as costo_viaje,
       coalesce((select sum(ri.kg) from insa.guia_remitos gr
                  join insa.remito_items ri on ri.remito_id = gr.remito_id
                  where gr.guia_id = g.id), 0) as kg_carga,
       (select count(*) from insa.guia_remitos gr where gr.guia_id = g.id) as remitos,
       exists (select 1 from insa.guia_remitos gr join insa.remitos r on r.id = gr.remito_id
                where gr.guia_id = g.id
                  and (r.nro_remito_legal is null or (o.requiere_cot and r.nro_cot is null))) as falta_documentacion
from insa.guias g
join insa.obras o on o.id = g.obra_id
left join insa.vehiculos v on v.id = g.vehiculo_id;

-- ─────────────────────────── Costos reales por obra (OB-04) ───────────────────────────
-- Una fila por imputación; monto en ARS y su equivalente en USD al tipo de cambio de la fecha.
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
)
select b.*, round(b.monto_ars / nullif(insa.tc_a_fecha(b.fecha), 0), 2) as monto_usd
from base b;

-- ─────────────────────────── Presupuesto vs real por rubro (OB-07) ───────────────────────────
create or replace view insa.v_obra_rubros with (security_invoker = true) as
with pres as (
  select obra_id, rubro,
         sum(insa.a_ars(monto, moneda, tc, fecha)) as presupuesto_ars,
         sum(case when moneda = 'USD' then monto
                  else monto / nullif(insa.tc_a_fecha(fecha), 0) end) as presupuesto_usd
    from insa.presupuesto_items group by obra_id, rubro
),
real as (
  select obra_id, rubro, sum(monto_ars) as real_ars, sum(monto_usd) as real_usd
    from insa.v_costos_reales group by obra_id, rubro
)
select coalesce(p.obra_id, r.obra_id) as obra_id,
       coalesce(p.rubro, r.rubro) as rubro,
       round(coalesce(p.presupuesto_ars, 0), 2) as presupuesto_ars,
       round(coalesce(r.real_ars, 0), 2) as real_ars,
       round(coalesce(p.presupuesto_usd, 0), 2) as presupuesto_usd,
       round(coalesce(r.real_usd, 0), 2) as real_usd
from pres p
full join real r on r.obra_id = p.obra_id and r.rubro = p.rubro;

-- ─────────────────────────── Tablero por obra (TB-01, PL-03, PL-09) ───────────────────────────
-- Margen proyectado en USD: costo estimado al terminar = real + presupuesto × (1 − avance).
-- Se mide en USD porque con inflación un real en pesos históricos no es comparable con un
-- contrato en dólares.
create or replace view insa.v_tablero_obras with (security_invoker = true) as
with tc as (select insa.tc_a_fecha(current_date) as hoy),
costos as (
  select obra_id, sum(presupuesto_usd) as pres_usd, sum(real_usd) as real_usd,
         sum(presupuesto_ars) as pres_ars, sum(real_ars) as real_ars
    from insa.v_obra_rubros group by obra_id
),
avance as (
  select obra_id,
         sum(peso * avance_real) / nullif(sum(peso), 0) as avance_real,
         sum(peso * case
               when current_date >= fecha_fin_plan then 100
               when current_date <  fecha_inicio_plan then 0
               else 100.0 * (current_date - fecha_inicio_plan + 1) / (fecha_fin_plan - fecha_inicio_plan + 1)
             end) / nullif(sum(peso), 0) as avance_plan
    from insa.obra_etapas group by obra_id
),
partes as (
  select obra_id,
         sum(kg_montados) as kg_montados,
         sum(hh_trabajadas) as hh_trabajadas,
         sum(hh_perdidas) as hh_perdidas,
         sum(hh_perdidas_cliente) as hh_perdidas_cliente,
         max(fecha) as ultimo_parte,
         count(*) filter (where estado = 'borrador') as partes_abiertos
    from insa.v_parte_costos group by obra_id
),
docs as (
  select r.obra_id,
         count(*) filter (where r.estado in ('en_viaje', 'recibido')
                          and (r.nro_remito_legal is null or (o.requiere_cot and r.nro_cot is null))) as remitos_sin_doc
    from insa.remitos r join insa.obras o on o.id = r.obra_id
   group by r.obra_id
)
select o.id, o.codigo, o.nombre, c.razon_social as cliente, o.localidad, o.provincia, o.estado,
       o.moneda_contrato, o.monto_contrato, o.kg_previstos, o.fecha_inicio, o.fecha_fin_prevista,
       case when o.moneda_contrato = 'USD' then o.monto_contrato
            else round(o.monto_contrato / nullif(coalesce(o.tc_contrato, tc.hoy), 0), 2) end as contrato_usd,
       tc.hoy as tc_hoy,
       round(coalesce(co.pres_usd, 0), 2) as presupuesto_usd,
       round(coalesce(co.real_usd, 0), 2) as real_usd,
       round(coalesce(co.pres_ars, 0), 2) as presupuesto_ars,
       round(coalesce(co.real_ars, 0), 2) as real_ars,
       round(coalesce(av.avance_real, 0), 1) as avance_real,
       round(coalesce(av.avance_plan, 0), 1) as avance_plan,
       round(coalesce(co.real_usd, 0) + coalesce(co.pres_usd, 0) * (1 - coalesce(av.avance_real, 0) / 100), 2) as costo_proyectado_usd,
       round(case when o.moneda_contrato = 'USD' then o.monto_contrato
                  else o.monto_contrato / nullif(coalesce(o.tc_contrato, tc.hoy), 0) end
             - (coalesce(co.real_usd, 0) + coalesce(co.pres_usd, 0) * (1 - coalesce(av.avance_real, 0) / 100)), 2) as margen_proyectado_usd,
       coalesce(pa.kg_montados, 0) as kg_montados,
       coalesce(pa.hh_trabajadas, 0) as hh_trabajadas,
       coalesce(pa.hh_perdidas, 0) as hh_perdidas,
       coalesce(pa.hh_perdidas_cliente, 0) as hh_perdidas_cliente,
       round(100 * coalesce(pa.hh_perdidas, 0) / nullif(pa.hh_trabajadas, 0), 1) as pct_improductivo,
       round(pa.kg_montados / nullif(pa.hh_trabajadas - pa.hh_perdidas, 0), 1) as kg_por_hh,
       pa.ultimo_parte,
       coalesce(pa.partes_abiertos, 0) as partes_abiertos,
       coalesce(d.remitos_sin_doc, 0) as remitos_sin_doc
from insa.obras o
join insa.clientes c on c.id = o.cliente_id
cross join tc
left join costos co on co.obra_id = o.id
left join avance av on av.obra_id = o.id
left join partes pa on pa.obra_id = o.id
left join docs d on d.obra_id = o.id;

-- ─────────────────────────── Caja chica por líder (RE-01, APP-02, APP-05) ───────────────────────────
-- Saldo = entregado − gastos aprobados − devoluciones.
-- Saldo proyectado descuenta además los gastos pendientes.
-- A reponer = fondo fijo − saldo (lo que hay que darle al líder para volver al fondo fijo).
create or replace view insa.v_cajas with (security_invoker = true) as
with m as (
  select caja_id,
         sum(monto) filter (where tipo = 'entrega') as entregado,
         sum(monto) filter (where tipo = 'gasto' and estado = 'aprobado') as gastos_aprobados,
         sum(monto) filter (where tipo = 'gasto' and estado = 'pendiente') as gastos_pendientes,
         count(*) filter (where tipo = 'gasto' and estado = 'pendiente') as cant_pendientes,
         sum(monto) filter (where tipo = 'devolucion') as devuelto
    from insa.caja_movimientos group by caja_id
)
select c.id, c.empleado_id, e.nombre as lider, e.legajo, o.nombre as obra_actual, c.fondo_fijo, c.activa,
       coalesce(m.entregado, 0) as entregado,
       coalesce(m.gastos_aprobados, 0) as gastos_aprobados,
       coalesce(m.gastos_pendientes, 0) as gastos_pendientes,
       coalesce(m.cant_pendientes, 0) as cant_pendientes,
       coalesce(m.devuelto, 0) as devuelto,
       coalesce(m.entregado, 0) - coalesce(m.gastos_aprobados, 0) - coalesce(m.devuelto, 0) as saldo,
       coalesce(m.entregado, 0) - coalesce(m.gastos_aprobados, 0) - coalesce(m.devuelto, 0)
         - coalesce(m.gastos_pendientes, 0) as saldo_proyectado,
       greatest(c.fondo_fijo - (coalesce(m.entregado, 0) - coalesce(m.gastos_aprobados, 0) - coalesce(m.devuelto, 0)), 0) as a_reponer
from insa.cajas c
join insa.empleados e on e.id = c.empleado_id
left join insa.obras o on o.id = e.obra_id
left join m on m.caja_id = c.id;

-- ─────────────────────────── Remitos con alertas (ST-04) ───────────────────────────
create or replace view insa.v_remitos with (security_invoker = true) as
select r.*, o.codigo as obra_codigo, o.nombre as obra_nombre, o.requiere_cot,
       d.nombre as origen,
       ord.numero as orden_numero,
       coalesce((select sum(kg) from insa.remito_items i where i.remito_id = r.id), 0) as kg_total,
       (select count(*) from insa.remito_items i where i.remito_id = r.id) as items,
       g.numero as guia_numero,
       (r.estado in ('en_viaje', 'recibido') and r.nro_remito_legal is null) as falta_legal,
       (r.estado in ('en_viaje', 'recibido') and o.requiere_cot and r.nro_cot is null) as falta_cot
from insa.remitos r
join insa.obras o on o.id = r.obra_id
join insa.depositos d on d.id = r.origen_id
left join insa.ordenes ord on ord.id = r.orden_id
left join insa.guia_remitos gr on gr.remito_id = r.id
left join insa.guias g on g.id = gr.guia_id;

-- ─────────────────────────── Días perdidos por causa (PL-06, PL-07) ───────────────────────────
create or replace view insa.v_perdidas with (security_invoker = true) as
select pa.obra_id, o.codigo as obra_codigo, pa.fecha, pp.causa, pp.responsable, pp.horas_hombre, pp.descripcion,
       round(pp.horas_hombre * pc.costo_mo / nullif(pc.hh_trabajadas, 0), 2) as costo_ars
from insa.parte_perdidas pp
join insa.partes pa on pa.id = pp.parte_id
join insa.obras o on o.id = pa.obra_id
join insa.v_parte_costos pc on pc.parte_id = pa.id;

-- ─────────────────────────── Permisos ───────────────────────────
-- Solo acceden los usuarios dados de alta en insa.perfiles y activos. Un usuario del otro sistema
-- alojado en el mismo proyecto (mismo auth.users) no ve nada de INSA.
-- DEMO: dentro de INSA todos leen y escriben todo. Antes de producción se reemplaza por
-- políticas por rol y por obra (US-02, NF-03). Los anónimos no ven nada.
create or replace function insa.es_usuario() returns boolean
language sql stable security definer set search_path = insa as $$
  select exists (select 1 from insa.perfiles where id = auth.uid() and activo)
$$;
grant execute on function insa.es_usuario() to authenticated;

do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'insa' loop
    execute format('alter table insa.%I enable row level security', t);
    execute format('create policy demo_autenticados on insa.%I for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario())', t);
    execute format('grant select, insert, update, delete on insa.%I to authenticated', t);
  end loop;
end $$;

-- La auditoría solo se lee: nadie la modifica desde la app
drop policy demo_autenticados on insa.auditoria;
-- Cada usuario ve su propio perfil aunque no esté activo (para que la app explique el porqué)
drop policy demo_autenticados on insa.perfiles;
create policy perfiles_lectura on insa.perfiles for select to authenticated using (id = auth.uid() or insa.es_usuario());
create policy perfiles_edicion on insa.perfiles for update to authenticated using (insa.es_usuario()) with check (insa.es_usuario());
create policy auditoria_lectura on insa.auditoria for select to authenticated using (insa.es_usuario());
revoke insert, update, delete on insa.auditoria from authenticated;

grant select on insa.v_parte_costos, insa.v_guias, insa.v_costos_reales, insa.v_obra_rubros,
  insa.v_tablero_obras, insa.v_cajas, insa.v_remitos, insa.v_perdidas to authenticated;
grant usage on all sequences in schema insa to authenticated;
grant execute on function insa.cerrar_parte(bigint) to authenticated;

-- ===== migrations/20261217000003_fase0_piezas_reportes.sql =====
-- INSA · Fase 0 · Identificación de piezas (QR), pre-liquidación de jornales e indicadores de obra

-- ─────────────────────────── Piezas con código OBRA-MARCA-NN ───────────────────────────
create type insa.estado_pieza as enum
  ('en_bom', 'en_fabricacion', 'terminada', 'despachada', 'pendiente_montaje', 'montada');

create table insa.piezas (
  id bigint generated always as identity primary key,
  obra_id bigint not null references insa.obras (id),
  marca text not null,                 -- marca del plano: C1, V3, CL2…
  nro int not null check (nro > 0),    -- correlativo dentro de la marca
  codigo text not null unique,         -- OBRA-MARCA-NN, va en la etiqueta QR
  descripcion text,
  perfil text,
  kg_teoricos numeric(10,1),
  kg_reales numeric(10,1),
  estado insa.estado_pieza not null default 'en_bom',
  orden_id bigint references insa.ordenes (id),
  remito_id bigint references insa.remitos (id),
  fecha_montaje date,
  foto_montaje text,
  actualizado_en timestamptz not null default now(),
  unique (obra_id, marca, nro),
  check (estado <> 'montada' or fecha_montaje is not null)
);
create index on insa.piezas (obra_id);

create or replace function insa.piezas_codigo() returns trigger language plpgsql as $$
begin
  new.marca := upper(trim(new.marca));
  if new.codigo is null or tg_op = 'UPDATE' then
    new.codigo := (select codigo from insa.obras where id = new.obra_id)
                  || '-' || new.marca || '-' || lpad(new.nro::text, 2, '0');
  end if;
  new.actualizado_en := now();
  return new;
end $$;
create trigger piezas_cod before insert or update on insa.piezas
  for each row execute function insa.piezas_codigo();

create table insa.pieza_historial (
  id bigint generated always as identity primary key,
  pieza_id bigint not null references insa.piezas (id) on delete cascade,
  estado_anterior insa.estado_pieza,
  estado_nuevo insa.estado_pieza not null,
  usuario uuid default auth.uid(),
  fecha timestamptz not null default now()
);
create or replace function insa.historial_pieza() returns trigger language plpgsql as $$
begin
  if tg_op = 'INSERT' or new.estado is distinct from old.estado then
    insert into insa.pieza_historial (pieza_id, estado_anterior, estado_nuevo)
    values (new.id, case when tg_op = 'UPDATE' then old.estado end, new.estado);
  end if;
  return new;
end $$;
create trigger piezas_hist after insert or update on insa.piezas
  for each row execute function insa.historial_pieza();
create trigger piezas_audit after insert or update or delete on insa.piezas
  for each row execute function insa.auditar();

-- Resumen de piezas por obra: lo que el cliente puede ver como "ya instalado"
create or replace view insa.v_piezas_obra with (security_invoker = true) as
select obra_id,
       count(*) as piezas,
       count(*) filter (where estado = 'montada') as montadas,
       count(*) filter (where estado = 'pendiente_montaje') as en_obra_sin_montar,
       count(*) filter (where estado in ('en_bom', 'en_fabricacion', 'terminada')) as en_planta,
       coalesce(sum(coalesce(kg_reales, kg_teoricos)), 0) as kg_total,
       coalesce(sum(coalesce(kg_reales, kg_teoricos)) filter (where estado = 'montada'), 0) as kg_montados
from insa.piezas group by obra_id;

-- ─────────────────────────── Pre-liquidación de jornales por quincena (PE-05) ───────────────────────────
-- Operativa, no legal: horas por empleado y convenio desde los partes, valorizadas.
-- Quincena 1 = días 1 a 15; quincena 2 = 16 a fin de mes.
create or replace view insa.v_preliquidacion with (security_invoker = true) as
with p as (
  select (select valor from insa.parametros where clave = 'cargas_sociales_pct') / 100 as cargas,
         (select valor from insa.parametros where clave = 'fondo_cese_uocra_pct') / 100 as cese,
         (select valor from insa.parametros where clave = 'recargo_hora_extra_pct') / 100 as extra
)
select to_char(pa.fecha, 'YYYY-MM') || case when extract(day from pa.fecha) <= 15 then '-Q1' else '-Q2' end as quincena,
       e.id as empleado_id, e.legajo, e.nombre, e.convenio, e.categoria, e.valor_hora,
       count(distinct pa.fecha) as dias,
       string_agg(distinct o.codigo, ', ') as obras,
       sum(l.horas_normales) as horas_normales,
       sum(l.horas_extra) as horas_extra,
       round(sum(l.horas_normales * e.valor_hora), 2) as importe_normales,
       round(sum(l.horas_extra * e.valor_hora * (1 + p.extra)), 2) as importe_extras,
       round(sum((l.horas_normales + l.horas_extra * (1 + p.extra)) * e.valor_hora), 2) as bruto,
       round(sum((l.horas_normales + l.horas_extra * (1 + p.extra)) * e.valor_hora) * p.cargas, 2) as cargas_estimadas,
       round(case when e.convenio = 'UOCRA'
                  then sum((l.horas_normales + l.horas_extra * (1 + p.extra)) * e.valor_hora) * p.cese else 0 end, 2) as fondo_cese,
       bool_or(pa.estado = 'borrador') as incluye_partes_abiertos
from insa.parte_lineas l
join insa.partes pa on pa.id = l.parte_id
join insa.obras o on o.id = pa.obra_id
join insa.empleados e on e.id = l.empleado_id
cross join p
group by 1, e.id, e.legajo, e.nombre, e.convenio, e.categoria, e.valor_hora, p.cargas, p.cese;

-- Alerta de encuadre (PE-13): un UOM en un parte de obra (los partes de la fase 0 son de montaje)
create or replace view insa.v_alertas_convenio with (security_invoker = true) as
select pa.fecha, o.codigo as obra_codigo, e.legajo, e.nombre, e.convenio
from insa.parte_lineas l
join insa.partes pa on pa.id = l.parte_id
join insa.obras o on o.id = pa.obra_id
join insa.empleados e on e.id = l.empleado_id
where e.convenio = 'UOM';

-- ─────────────────────────── Indicadores de estado de obra ───────────────────────────
-- CPI = valor ganado / costo real (valor ganado = presupuesto × avance real). <1 gasta de más.
-- SPI = avance real / avance planificado. <1 viene atrasada.
-- Semáforo: verde ≥ 0,95; amarillo 0,85–0,95; rojo < 0,85.
-- Atraso de carga: partes cargados después del mediodía del día siguiente (NF-02).
create or replace view insa.v_estado_obras with (security_invoker = true) as
with carga as (
  select obra_id,
         count(*) as partes,
         count(*) filter (where cargado_en > (fecha + 1) + time '12:00') as partes_tarde
    from insa.partes group by obra_id
)
select t.*,
       round(t.presupuesto_usd * t.avance_real / 100 / nullif(t.real_usd, 0), 2) as cpi,
       round(t.avance_real / nullif(t.avance_plan, 0), 2) as spi,
       case when t.real_usd = 0 then 'gris'
            when t.presupuesto_usd * t.avance_real / 100 / t.real_usd >= 0.95 then 'verde'
            when t.presupuesto_usd * t.avance_real / 100 / t.real_usd >= 0.85 then 'amarillo'
            else 'rojo' end as semaforo_costo,
       case when t.avance_plan = 0 then 'gris'
            when t.avance_real / t.avance_plan >= 0.95 then 'verde'
            when t.avance_real / t.avance_plan >= 0.85 then 'amarillo'
            else 'rojo' end as semaforo_plazo,
       round(t.real_ars / nullif(t.kg_montados, 0), 0) as costo_ars_por_kg_montado,
       round(t.real_usd / nullif(t.kg_montados, 0), 2) as costo_usd_por_kg_montado,
       coalesce(ca.partes, 0) as partes_cargados,
       coalesce(ca.partes_tarde, 0) as partes_tarde,
       current_date - t.ultimo_parte as dias_desde_ultimo_parte,
       coalesce(pz.piezas, 0) as piezas, coalesce(pz.montadas, 0) as piezas_montadas,
       coalesce(pz.en_obra_sin_montar, 0) as piezas_en_obra_sin_montar
from insa.v_tablero_obras t
left join carga ca on ca.obra_id = t.id
left join insa.v_piezas_obra pz on pz.obra_id = t.id;

-- ─────────────────────────── Permisos ───────────────────────────
alter table insa.piezas enable row level security;
alter table insa.pieza_historial enable row level security;
create policy demo_autenticados on insa.piezas for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario());
create policy demo_autenticados on insa.pieza_historial for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario());
grant select, insert, update, delete on insa.piezas, insa.pieza_historial to authenticated;
grant select on insa.v_piezas_obra, insa.v_preliquidacion, insa.v_alertas_convenio, insa.v_estado_obras to authenticated;

-- ===== migrations/20261217000004_fase0_vales_entregas_fotos.sql =====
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

-- ===== migrations/20261217000005_fase0_stock_equipos.sql =====
-- INSA · Fase 0 · Stock por depósito, vehículos y equipos con ubicación, agenda de reservas

-- ─────────────────────────── Catálogo y movimientos de stock (ST-01, ST-02, ST-03, ST-07) ───────────────────────────
create type insa.familia_material as enum ('chapa', 'perfil', 'bulon', 'consumible', 'pintura', 'cerramiento', 'otro');
create type insa.tipo_mov_stock as enum ('ingreso', 'transferencia', 'consumo', 'ajuste');

create table insa.materiales (
  id bigint generated always as identity primary key,
  codigo text not null unique,
  descripcion text not null,
  familia insa.familia_material not null,
  unidad text not null default 'kg',
  kg_por_unidad numeric(12,3),           -- para pasar unidades a kg (por ejemplo, una plancha)
  calidad text,                          -- F-24, F-36…
  stock_minimo numeric(12,2),
  activo boolean not null default true
);

alter table insa.depositos add column responsable text;

create table insa.stock_movimientos (
  id bigint generated always as identity primary key,
  fecha date not null default current_date,
  tipo insa.tipo_mov_stock not null,
  material_id bigint not null references insa.materiales (id),
  origen_id bigint references insa.depositos (id),
  destino_id bigint references insa.depositos (id),
  cantidad numeric(14,3) not null check (cantidad <> 0),
  costo_unitario numeric(14,2),          -- obligatorio en ingresos: base del costo promedio
  obra_id bigint references insa.obras (id),  -- obra a la que se imputa (ingreso directo o consumo)
  referencia text,                       -- remito del proveedor, vale, OC…
  vale_id bigint references insa.vales_produccion (id) on delete cascade,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now(),
  check (tipo <> 'ingreso' or (destino_id is not null and origen_id is null and costo_unitario is not null and cantidad > 0)),
  check (tipo <> 'transferencia' or (origen_id is not null and destino_id is not null and origen_id <> destino_id and cantidad > 0)),
  check (tipo <> 'consumo' or (origen_id is not null and destino_id is null and cantidad > 0)),
  check (tipo <> 'ajuste' or (coalesce(origen_id, destino_id) is not null))
);
create index on insa.stock_movimientos (material_id);

-- Stock por depósito y material, valorizado a costo promedio ponderado de los ingresos
create or replace view insa.v_stock with (security_invoker = true) as
with mov as (
  select destino_id as deposito_id, material_id, cantidad from insa.stock_movimientos where destino_id is not null and tipo <> 'ajuste'
  union all
  select origen_id, material_id, -cantidad from insa.stock_movimientos where origen_id is not null and tipo <> 'ajuste'
  union all
  select coalesce(destino_id, origen_id), material_id, cantidad from insa.stock_movimientos where tipo = 'ajuste'
),
prom as (
  select material_id, sum(cantidad * costo_unitario) / nullif(sum(cantidad), 0) as costo_promedio
    from insa.stock_movimientos where tipo = 'ingreso' group by material_id
)
select d.id as deposito_id, d.nombre as deposito, d.tipo as tipo_deposito,
       m.id as material_id, m.codigo, m.descripcion, m.familia, m.unidad, m.calidad, m.stock_minimo,
       sum(mov.cantidad) as cantidad,
       round(sum(mov.cantidad) * coalesce(m.kg_por_unidad, case when m.unidad = 'kg' then 1 end), 1) as kg,
       round(p.costo_promedio, 2) as costo_promedio,
       round(sum(mov.cantidad) * p.costo_promedio, 2) as valor
from mov
join insa.depositos d on d.id = mov.deposito_id
join insa.materiales m on m.id = mov.material_id
left join prom p on p.material_id = m.id
group by d.id, d.nombre, d.tipo, m.id, m.codigo, m.descripcion, m.familia, m.unidad, m.calidad, m.stock_minimo, m.kg_por_unidad, p.costo_promedio
having sum(mov.cantidad) <> 0;

-- No se puede sacar de un depósito más de lo que tiene
create or replace function insa.validar_stock() returns trigger language plpgsql as $$
declare disponible numeric;
begin
  if new.origen_id is not null and new.tipo in ('transferencia', 'consumo') then
    select coalesce(sum(cantidad), 0) into disponible from insa.v_stock
     where deposito_id = new.origen_id and material_id = new.material_id;
    if disponible < new.cantidad then
      raise exception 'Stock insuficiente: hay % y se quieren sacar %', disponible, new.cantidad;
    end if;
  end if;
  return new;
end $$;
create trigger stock_valida before insert on insa.stock_movimientos for each row execute function insa.validar_stock();
create trigger stock_audit after insert or update or delete on insa.stock_movimientos for each row execute function insa.auditar();
create trigger materiales_audit after insert or update or delete on insa.materiales for each row execute function insa.auditar();

-- El vale de producción puede tomar material del catálogo: descuenta el stock de planta
alter table insa.vale_materiales add column material_id bigint references insa.materiales (id);

create or replace function insa.vale_consume_stock() returns trigger language plpgsql as $$
declare v_planta bigint; v_obra bigint; v_fecha date; v_num int;
begin
  if new.material_id is null then return new; end if;
  select id into v_planta from insa.depositos where tipo = 'planta' order by id limit 1;
  select o.obra_id, v.fecha, v.numero into v_obra, v_fecha, v_num
    from insa.vales_produccion v join insa.ordenes o on o.id = v.orden_id where v.id = new.vale_id;
  insert into insa.stock_movimientos (fecha, tipo, material_id, origen_id, cantidad, obra_id, referencia, vale_id)
  values (v_fecha, 'consumo', new.material_id, v_planta, new.cantidad, v_obra, 'Vale de producción N° ' || v_num, new.vale_id);
  return new;
end $$;
create trigger vale_mat_stock after insert on insa.vale_materiales for each row execute function insa.vale_consume_stock();

-- ─────────────────────────── Vehículos y equipos con ubicación (APP-09, ST-10) ───────────────────────────
create type insa.tipo_equipo as enum ('vehiculo', 'elevador', 'manipulador', 'grua', 'generador', 'soldadora', 'otro');

alter table insa.vehiculos add column ubicacion_obra_id bigint references insa.obras (id);
alter table insa.vehiculos add column ubicacion text;

create table insa.equipos (
  id bigint generated always as identity primary key,
  codigo text not null unique,
  descripcion text not null,
  tipo insa.tipo_equipo not null,
  propio boolean not null default true,
  proveedor text,                        -- si es alquilado
  costo_diario numeric(14,2),            -- para imputar a la obra en fases siguientes
  ubicacion_obra_id bigint references insa.obras (id),
  ubicacion text,                        -- "Planta", "Taller del proveedor"…
  activo boolean not null default true
);
create trigger equipos_audit after insert or update or delete on insa.equipos for each row execute function insa.auditar();

-- Agenda: reservas de vehículos o equipos por obra
create table insa.reservas (
  id bigint generated always as identity primary key,
  vehiculo_id bigint references insa.vehiculos (id),
  equipo_id bigint references insa.equipos (id),
  obra_id bigint references insa.obras (id),
  desde date not null,
  hasta date not null,
  nota text,
  cargado_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now(),
  check (num_nonnulls(vehiculo_id, equipo_id) = 1),
  check (hasta >= desde)
);

-- Un recurso no puede estar reservado dos veces en las mismas fechas
create or replace function insa.validar_reserva() returns trigger language plpgsql as $$
declare choque record;
begin
  select r.desde, r.hasta, o.codigo into choque
    from insa.reservas r left join insa.obras o on o.id = r.obra_id
   where r.id is distinct from new.id
     and (r.vehiculo_id = new.vehiculo_id or r.equipo_id = new.equipo_id)
     and r.desde <= new.hasta and new.desde <= r.hasta
   limit 1;
  if found then
    raise exception 'Ya está reservado del % al % (%)', to_char(choque.desde, 'DD/MM'), to_char(choque.hasta, 'DD/MM'), coalesce(choque.codigo, 'sin obra');
  end if;
  return new;
end $$;
create trigger reservas_valida before insert or update on insa.reservas for each row execute function insa.validar_reserva();
create trigger reservas_audit after insert or update or delete on insa.reservas for each row execute function insa.auditar();

-- ─────────────────────────── Costos reales: suma el material enviado a obra ───────────────────────────
-- Lo que entra o se transfiere a un depósito de obra se imputa a esa obra al costo promedio.
-- El consumo en planta ya entra por el vale de producción: no se cuenta dos veces.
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
  union all
  select d.obra_id, s.fecha,
         case when m.familia in ('chapa', 'perfil') then 'acero' when m.familia = 'cerramiento' then 'cerramientos' else 'otros' end::insa.rubro_costo,
         'Material a obra',
         m.descripcion || ' × ' || (s.cantidad::float8)::text || ' ' || m.unidad || coalesce(' (' || s.referencia || ')', ''),
         s.cantidad * coalesce(s.costo_unitario, (select sum(i.cantidad * i.costo_unitario) / nullif(sum(i.cantidad), 0)
                                                   from insa.stock_movimientos i where i.tipo = 'ingreso' and i.material_id = s.material_id))
    from insa.stock_movimientos s
    join insa.depositos d on d.id = s.destino_id and d.tipo = 'obra'
    join insa.materiales m on m.id = s.material_id
   where s.tipo in ('ingreso', 'transferencia')
  union all
  select s.obra_id, s.fecha,
         case when m.familia in ('chapa', 'perfil') then 'acero' when m.familia = 'cerramiento' then 'cerramientos' else 'otros' end::insa.rubro_costo,
         'Consumo de stock',
         m.descripcion || ' × ' || (s.cantidad::float8)::text || ' ' || m.unidad || coalesce(' (' || s.referencia || ')', ''),
         s.cantidad * (select sum(i.cantidad * i.costo_unitario) / nullif(sum(i.cantidad), 0)
                         from insa.stock_movimientos i where i.tipo = 'ingreso' and i.material_id = s.material_id)
    from insa.stock_movimientos s
    join insa.materiales m on m.id = s.material_id
   where s.tipo = 'consumo' and s.vale_id is null and s.obra_id is not null
)
select b.*, round(b.monto_ars / nullif(insa.tc_a_fecha(b.fecha), 0), 2) as monto_usd
from base b;

-- ─────────────────────────── Permisos ───────────────────────────
do $$
declare t text;
begin
  foreach t in array array['materiales', 'stock_movimientos', 'equipos', 'reservas'] loop
    execute format('alter table insa.%I enable row level security', t);
    execute format('create policy demo_autenticados on insa.%I for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario())', t);
    execute format('grant select, insert, update, delete on insa.%I to authenticated', t);
  end loop;
end $$;
grant select on insa.v_stock to authenticated;

-- ===== migrations/20261217000006_fase0_compras.sql =====
-- INSA · Fase 0 · Compras: proveedores, órdenes de compra y recepción contra remito del proveedor
-- La recepción de material de catálogo genera el ingreso al depósito (stock) al precio de la OC.
-- La recepción de un ítem sin material (servicio, alquiler, flete) se carga como costo de la obra.

create type insa.estado_oc as enum ('borrador', 'aprobada', 'enviada', 'parcial', 'recibida', 'anulada');

create table insa.proveedores (
  id bigint generated always as identity primary key,
  razon_social text not null unique,
  cuit text check (cuit is null or insa.cuit_valido(cuit)),
  rubro text,                            -- acero, bulonería, alquiler de equipos, fletes…
  contacto text,
  telefono text,
  email text,
  condicion_pago text,                   -- contado, 30 días, cheque 60…
  activo boolean not null default true
);

create sequence insa.oc_numero_seq start 1;

create table insa.ordenes_compra (
  id bigint generated always as identity primary key,
  numero int not null unique default nextval('insa.oc_numero_seq'),
  fecha date not null default current_date,
  proveedor_id bigint not null references insa.proveedores (id),
  obra_id bigint references insa.obras (id),            -- vacío = compra para stock general
  deposito_id bigint references insa.depositos (id),    -- dónde se recibe el material
  moneda insa.moneda not null default 'ARS',
  tc numeric(14,4),                                     -- si es en USD y se pactó un tipo de cambio
  fecha_entrega date,
  condicion_pago text,
  estado insa.estado_oc not null default 'borrador',
  observaciones text,
  creada_por uuid references insa.perfiles (id) default auth.uid(),
  aprobada_por uuid references insa.perfiles (id),
  aprobada_en timestamptz,
  creado_en timestamptz not null default now(),
  constraint oc_quien_carga_no_aprueba check (aprobada_por is null or aprobada_por is distinct from creada_por)
);

create table insa.oc_items (
  id bigint generated always as identity primary key,
  oc_id bigint not null references insa.ordenes_compra (id) on delete cascade,
  material_id bigint references insa.materiales (id),   -- vacío = servicio o ítem que no va a stock
  descripcion text not null,
  cantidad numeric(14,3) not null check (cantidad > 0),
  unidad text not null default 'u',
  precio_unitario numeric(16,2) not null check (precio_unitario >= 0),
  rubro insa.rubro_costo not null default 'otros'      -- a qué rubro de la obra va si no es material de stock
);
create index on insa.oc_items (oc_id);

create table insa.recepciones (
  id bigint generated always as identity primary key,
  oc_id bigint not null references insa.ordenes_compra (id),
  fecha date not null default current_date,
  deposito_id bigint references insa.depositos (id),
  remito_proveedor text,                 -- número del remito del proveedor
  foto text,                             -- foto del remito en el bucket 'insa'
  observaciones text,
  recibido_por uuid references insa.perfiles (id) default auth.uid(),
  creado_en timestamptz not null default now()
);

create table insa.recepcion_items (
  id bigint generated always as identity primary key,
  recepcion_id bigint not null references insa.recepciones (id) on delete cascade,
  oc_item_id bigint not null references insa.oc_items (id),
  cantidad numeric(14,3) not null check (cantidad > 0),
  stock_movimiento_id bigint references insa.stock_movimientos (id),
  costo_obra_id bigint references insa.costos_obra (id)
);

alter table insa.costos_obra add column recepcion_item_id bigint references insa.recepcion_items (id);

-- Solo se recibe una OC aprobada; no se recibe más de lo pedido; genera stock o costo de obra y actualiza el estado
create or replace function insa.recibir_item() returns trigger language plpgsql as $$
declare
  oc insa.ordenes_compra; it insa.oc_items; r insa.recepciones;
  ya numeric; pedido numeric; recibido numeric; precio_ars numeric; prov text; mov bigint; costo bigint;
begin
  select * into r from insa.recepciones where id = new.recepcion_id;
  select * into it from insa.oc_items where id = new.oc_item_id;
  select * into oc from insa.ordenes_compra where id = r.oc_id;
  if it.oc_id <> oc.id then raise exception 'El ítem no pertenece a la orden de compra que se está recibiendo'; end if;
  if oc.estado not in ('aprobada', 'enviada', 'parcial') then
    raise exception 'La OC N° % está en estado "%": solo se recibe una OC aprobada', oc.numero, oc.estado;
  end if;
  select coalesce(sum(cantidad), 0) into ya from insa.recepcion_items where oc_item_id = it.id and id <> new.id;
  if ya + new.cantidad > it.cantidad then
    raise exception 'Se reciben más unidades de las pedidas en "%": pedido %, ya recibido %, ahora %', it.descripcion, it.cantidad, ya, new.cantidad;
  end if;

  precio_ars := insa.a_ars(it.precio_unitario, oc.moneda, oc.tc, r.fecha);
  select razon_social into prov from insa.proveedores where id = oc.proveedor_id;

  if it.material_id is not null then
    if coalesce(r.deposito_id, oc.deposito_id) is null then
      raise exception 'Indicá el depósito donde entra el material';
    end if;
    insert into insa.stock_movimientos (fecha, tipo, material_id, destino_id, cantidad, costo_unitario, obra_id, referencia)
    values (r.fecha, 'ingreso', it.material_id, coalesce(r.deposito_id, oc.deposito_id), new.cantidad, precio_ars, oc.obra_id,
            'OC N° ' || oc.numero || coalesce(' · remito ' || r.remito_proveedor, ''))
    returning id into mov;
    new.stock_movimiento_id := mov;
  else
    if oc.obra_id is null then
      raise exception 'El ítem "%" no es material de stock: la OC tiene que estar imputada a una obra', it.descripcion;
    end if;
    insert into insa.costos_obra (obra_id, fecha, rubro, descripcion, proveedor, comprobante, moneda, monto)
    values (oc.obra_id, r.fecha, it.rubro, 'OC N° ' || oc.numero || ': ' || it.descripcion, prov, r.remito_proveedor,
            'ARS', round(precio_ars * new.cantidad, 2))
    returning id into costo;
    new.costo_obra_id := costo;
  end if;
  return new;
end $$;
create trigger recepcion_item_valida before insert on insa.recepcion_items for each row execute function insa.recibir_item();

create or replace function insa.actualizar_estado_oc() returns trigger language plpgsql as $$
declare v_oc bigint; pendiente numeric; recibido numeric;
begin
  select r.oc_id into v_oc from insa.recepciones r where r.id = new.recepcion_id;
  select sum(greatest(i.cantidad - coalesce(x.rec, 0), 0)), sum(coalesce(x.rec, 0)) into pendiente, recibido
    from insa.oc_items i
    left join (select oc_item_id, sum(cantidad) rec from insa.recepcion_items group by oc_item_id) x on x.oc_item_id = i.id
   where i.oc_id = v_oc;
  update insa.ordenes_compra set estado = case when pendiente = 0 then 'recibida' else 'parcial' end::insa.estado_oc
   where id = v_oc;
  return new;
end $$;
create trigger recepcion_item_estado after insert on insa.recepcion_items for each row execute function insa.actualizar_estado_oc();

-- El vínculo recepción-costo se completa después de insertar el ítem
create or replace function insa.vincular_costo_recepcion() returns trigger language plpgsql as $$
begin
  if new.costo_obra_id is not null then
    update insa.costos_obra set recepcion_item_id = new.id where id = new.costo_obra_id;
  end if;
  return new;
end $$;
create trigger recepcion_item_vinculo after insert on insa.recepcion_items for each row execute function insa.vincular_costo_recepcion();

-- Una OC con ítems no se edita una vez aprobada (salvo anularla o cambiar su estado)
create or replace function insa.bloquear_items_oc() returns trigger language plpgsql as $$
declare est insa.estado_oc;
begin
  select estado into est from insa.ordenes_compra where id = coalesce(new.oc_id, old.oc_id);
  if est <> 'borrador' then raise exception 'La OC ya fue aprobada: sus ítems no se pueden cambiar'; end if;
  return coalesce(new, old);
end $$;
create trigger oc_items_bloqueo before insert or update or delete on insa.oc_items for each row execute function insa.bloquear_items_oc();

create or replace function insa.aprobar_oc(p_oc bigint) returns void language plpgsql as $$
begin
  update insa.ordenes_compra set estado = 'aprobada', aprobada_por = auth.uid(), aprobada_en = now()
   where id = p_oc and estado = 'borrador';
  if not found then raise exception 'La OC no está en borrador'; end if;
end $$;

-- Resumen de cada OC: total, recibido y pendiente
create or replace view insa.v_ordenes_compra with (security_invoker = true) as
select oc.id, oc.numero, oc.fecha, oc.estado, oc.moneda, oc.tc, oc.fecha_entrega, oc.condicion_pago, oc.observaciones,
       oc.proveedor_id, p.razon_social as proveedor, oc.obra_id, o.codigo as obra_codigo, o.nombre as obra,
       oc.deposito_id, d.nombre as deposito, oc.creada_por, pc.nombre as creada_por_nombre, oc.aprobada_por, pa.nombre as aprobada_por_nombre,
       coalesce(t.total, 0) as total,
       coalesce(t.total_recibido, 0) as total_recibido,
       coalesce(t.total, 0) - coalesce(t.total_recibido, 0) as total_pendiente,
       insa.a_ars(coalesce(t.total, 0), oc.moneda, oc.tc, oc.fecha) as total_ars,
       (oc.estado in ('aprobada', 'enviada', 'parcial') and oc.fecha_entrega < current_date) as atrasada
from insa.ordenes_compra oc
join insa.proveedores p on p.id = oc.proveedor_id
left join insa.obras o on o.id = oc.obra_id
left join insa.depositos d on d.id = oc.deposito_id
left join insa.perfiles pc on pc.id = oc.creada_por
left join insa.perfiles pa on pa.id = oc.aprobada_por
left join (
  select i.oc_id, sum(i.cantidad * i.precio_unitario) as total, sum(coalesce(x.rec, 0) * i.precio_unitario) as total_recibido
    from insa.oc_items i
    left join (select oc_item_id, sum(cantidad) rec from insa.recepcion_items group by oc_item_id) x on x.oc_item_id = i.id
   group by i.oc_id
) t on t.oc_id = oc.id;

create or replace view insa.v_oc_items with (security_invoker = true) as
select i.*, m.codigo as material_codigo, coalesce(x.rec, 0) as recibido, i.cantidad - coalesce(x.rec, 0) as pendiente
from insa.oc_items i
left join insa.materiales m on m.id = i.material_id
left join (select oc_item_id, sum(cantidad) rec from insa.recepcion_items group by oc_item_id) x on x.oc_item_id = i.id;

-- Costos reales: lo que viene de una OC se ve como "Compra", no como carga manual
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
  select obra_id, fecha, rubro, case when recepcion_item_id is null then 'Carga manual' else 'Compra' end,
         descripcion, insa.a_ars(monto, moneda, tc, fecha)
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
  union all
  select d.obra_id, s.fecha,
         case when m.familia in ('chapa', 'perfil') then 'acero' when m.familia = 'cerramiento' then 'cerramientos' else 'otros' end::insa.rubro_costo,
         'Material a obra',
         m.descripcion || ' × ' || (s.cantidad::float8)::text || ' ' || m.unidad || coalesce(' (' || s.referencia || ')', ''),
         s.cantidad * coalesce(s.costo_unitario, (select sum(i.cantidad * i.costo_unitario) / nullif(sum(i.cantidad), 0)
                                                   from insa.stock_movimientos i where i.tipo = 'ingreso' and i.material_id = s.material_id))
    from insa.stock_movimientos s
    join insa.depositos d on d.id = s.destino_id and d.tipo = 'obra'
    join insa.materiales m on m.id = s.material_id
   where s.tipo in ('ingreso', 'transferencia')
  union all
  select s.obra_id, s.fecha,
         case when m.familia in ('chapa', 'perfil') then 'acero' when m.familia = 'cerramiento' then 'cerramientos' else 'otros' end::insa.rubro_costo,
         'Consumo de stock',
         m.descripcion || ' × ' || (s.cantidad::float8)::text || ' ' || m.unidad || coalesce(' (' || s.referencia || ')', ''),
         s.cantidad * (select sum(i.cantidad * i.costo_unitario) / nullif(sum(i.cantidad), 0)
                         from insa.stock_movimientos i where i.tipo = 'ingreso' and i.material_id = s.material_id)
    from insa.stock_movimientos s
    join insa.materiales m on m.id = s.material_id
   where s.tipo = 'consumo' and s.vale_id is null and s.obra_id is not null
)
select b.*, round(b.monto_ars / nullif(insa.tc_a_fecha(b.fecha), 0), 2) as monto_usd
from base b;

-- ─────────────────────────── Permisos y auditoría ───────────────────────────
do $$
declare t text;
begin
  foreach t in array array['proveedores', 'ordenes_compra', 'oc_items', 'recepciones', 'recepcion_items'] loop
    execute format('alter table insa.%I enable row level security', t);
    execute format('create policy demo_autenticados on insa.%I for all to authenticated using (insa.es_usuario()) with check (insa.es_usuario())', t);
    execute format('grant select, insert, update, delete on insa.%I to authenticated', t);
    execute format('create trigger %I after insert or update or delete on insa.%I for each row execute function insa.auditar()', t || '_audit', t);
  end loop;
end $$;
grant usage on sequence insa.oc_numero_seq to authenticated;
grant select on insa.v_ordenes_compra, insa.v_oc_items to authenticated;
grant execute on function insa.aprobar_oc(bigint) to authenticated;

-- ===== migrations/20261221000007_fase0_comprobantes.sql =====
-- INSA · Fase 0 · Cada comprobante se graba en una sola operación (todo o nada) y con su lógica:
-- parte diario, entrega de fondos, vale de producción, remito / entrega de mercadería, guía de transporte,
-- orden de compra y recepción. Si una regla falla no queda nada a medias (ni números salteados con datos sueltos).

-- ─────────────────────────── Depósito propio para cada obra ───────────────────────────
create or replace function insa.deposito_de_obra(p_obra bigint) returns bigint language plpgsql as $$
declare d bigint; n text;
begin
  select id into d from insa.depositos where tipo = 'obra' and obra_id = p_obra order by id limit 1;
  if d is null then
    select 'Obra ' || nombre into n from insa.obras where id = p_obra;
    insert into insa.depositos (nombre, tipo, obra_id) values (n, 'obra', p_obra) returning id into d;
  end if;
  return d;
end $$;

create or replace function insa.obra_crea_deposito() returns trigger language plpgsql as $$
begin
  perform insa.deposito_de_obra(new.id);
  return new;
end $$;
create trigger obras_deposito after insert on insa.obras for each row execute function insa.obra_crea_deposito();

-- Costo promedio ponderado vigente de un material (base de valuación del stock)
create or replace function insa.costo_promedio(p_material bigint) returns numeric language sql stable as $$
  select round(sum(cantidad * costo_unitario) / nullif(sum(cantidad), 0), 2)
    from insa.stock_movimientos where tipo = 'ingreso' and material_id = p_material
$$;

-- ─────────────────────────── Parte diario ───────────────────────────
create or replace function insa.guardar_parte(p jsonb) returns bigint language plpgsql as $$
declare v_id bigint := nullif(p->>'id', '')::bigint; l jsonb; hh numeric := 0; hh_perd numeric := 0;
begin
  if (p->>'fecha')::date > current_date then raise exception 'La fecha del parte no puede ser futura'; end if;
  for l in select * from jsonb_array_elements(coalesce(p->'lineas', '[]')) loop
    if coalesce((l->>'horas_normales')::numeric, 0) + coalesce((l->>'horas_extra')::numeric, 0) > 16 then
      raise exception 'Un empleado no puede tener más de 16 horas en el día';
    end if;
    hh := hh + coalesce((l->>'horas_normales')::numeric, 0) + coalesce((l->>'horas_extra')::numeric, 0);
  end loop;
  select coalesce(sum((x->>'horas_hombre')::numeric), 0) into hh_perd from jsonb_array_elements(coalesce(p->'perdidas', '[]')) x;
  if hh_perd > hh then
    raise exception 'Las horas perdidas (%) no pueden superar las horas del personal presente (%)', hh_perd, hh;
  end if;

  if v_id is null then
    insert into insa.partes (obra_id, fecha, clima, tareas, kg_montados, novedades)
    values ((p->>'obra_id')::bigint, (p->>'fecha')::date, p->>'clima', nullif(p->>'tareas', ''), coalesce((p->>'kg_montados')::numeric, 0), nullif(p->>'novedades', ''))
    returning id into v_id;
  else
    update insa.partes set fecha = (p->>'fecha')::date, clima = p->>'clima', tareas = nullif(p->>'tareas', ''),
           kg_montados = coalesce((p->>'kg_montados')::numeric, 0), novedades = nullif(p->>'novedades', '')
     where id = v_id;
    delete from insa.parte_lineas where parte_id = v_id;
    delete from insa.parte_perdidas where parte_id = v_id;
  end if;
  insert into insa.parte_lineas (parte_id, empleado_id, horas_normales, horas_extra, tarea)
  select v_id, (x->>'empleado_id')::bigint, coalesce((x->>'horas_normales')::numeric, 0), coalesce((x->>'horas_extra')::numeric, 0), nullif(x->>'tarea', '')
    from jsonb_array_elements(coalesce(p->'lineas', '[]')) x;
  insert into insa.parte_perdidas (parte_id, causa, responsable, horas_hombre, descripcion)
  select v_id, (x->>'causa')::insa.causa_perdida, (x->>'responsable')::insa.responsable_perdida, (x->>'horas_hombre')::numeric, nullif(x->>'descripcion', '')
    from jsonb_array_elements(coalesce(p->'perdidas', '[]')) x where coalesce((x->>'horas_hombre')::numeric, 0) > 0;
  return v_id;
end $$;

-- Cerrar avisa si no se pudo (ya cerrado, o lo intenta quien lo cargó)
create or replace function insa.cerrar_parte(p_parte bigint) returns void language plpgsql security invoker as $$
declare v insa.partes;
begin
  select * into v from insa.partes where id = p_parte;
  if v.estado = 'cerrado' then raise exception 'El parte ya está cerrado'; end if;
  if v.cargado_por = auth.uid() then raise exception 'quien_carga_no_cierra'; end if;
  update insa.partes set estado = 'cerrado', cerrado_por = auth.uid(), cerrado_en = now() where id = p_parte;
end $$;

-- ─────────────────────────── Caja chica: entrega o devolución de fondos ───────────────────────────
create or replace function insa.entregar_fondos(p jsonb) returns bigint language plpgsql as $$
declare v_caja bigint; v_emp bigint := (p->>'empleado_id')::bigint; v_tipo insa.tipo_mov_caja := coalesce(p->>'tipo', 'entrega')::insa.tipo_mov_caja; saldo numeric;
begin
  if v_emp is null then raise exception 'Indicá a quién se entrega el dinero'; end if;
  if v_tipo not in ('entrega', 'devolucion') then raise exception 'Tipo de movimiento inválido'; end if;
  if (p->>'fecha')::date > current_date then raise exception 'La fecha no puede ser futura'; end if;
  if not exists (select 1 from insa.empleados where id = v_emp and activo) then raise exception 'La persona no está activa'; end if;
  select id into v_caja from insa.cajas where empleado_id = v_emp;
  if v_caja is null then
    if v_tipo = 'devolucion' then raise exception 'Esa persona no tiene caja chica: no hay fondos para devolver'; end if;
    insert into insa.cajas (empleado_id, fondo_fijo) values (v_emp, coalesce(nullif(p->>'fondo_fijo', '')::numeric, (p->>'monto')::numeric))
    returning id into v_caja;
  end if;
  if v_tipo = 'devolucion' then
    select c.saldo into saldo from insa.v_cajas c where c.id = v_caja;
    if (p->>'monto')::numeric > coalesce(saldo, 0) then raise exception 'Devuelve % y su saldo es %', p->>'monto', saldo; end if;
  end if;
  insert into insa.caja_movimientos (caja_id, tipo, fecha, monto, obra_id, descripcion, comprobante, estado)
  values (v_caja, v_tipo, (p->>'fecha')::date, (p->>'monto')::numeric, nullif(p->>'obra_id', '')::bigint, nullif(p->>'descripcion', ''), nullif(p->>'comprobante', ''), 'aprobado');
  return v_caja;
end $$;

-- ─────────────────────────── Vale de producción ───────────────────────────
create or replace function insa.registrar_vale(p jsonb) returns int language plpgsql as $$
declare o insa.ordenes; v_id bigint; v_num int; m jsonb; x jsonb; pz insa.piezas; costo numeric; hay boolean;
begin
  select * into o from insa.ordenes where id = (p->>'orden_id')::bigint;
  if o.id is null then raise exception 'Elegí la orden de trabajo'; end if;
  if o.estado not in ('aprobado', 'programado', 'en_fabricacion', 'en_control') then
    raise exception 'La orden % está "%": solo se fabrica con la orden aprobada', o.numero, o.estado;
  end if;
  if (p->>'fecha')::date > current_date then raise exception 'La fecha del vale no puede ser futura'; end if;
  hay := jsonb_array_length(coalesce(p->'materiales', '[]')) > 0 or coalesce((p->>'horas_taller')::numeric, 0) > 0
         or jsonb_array_length(coalesce(p->'piezas', '[]')) > 0;
  if not hay then raise exception 'El vale está vacío: cargá material, horas de taller o piezas terminadas'; end if;

  insert into insa.vales_produccion (fecha, orden_id, responsable, horas_taller, costo_hora_taller, observaciones)
  values ((p->>'fecha')::date, o.id, nullif(p->>'responsable', ''), coalesce((p->>'horas_taller')::numeric, 0),
          coalesce((p->>'costo_hora_taller')::numeric, 0), nullif(p->>'observaciones', ''))
  returning id, numero into v_id, v_num;

  for m in select * from jsonb_array_elements(coalesce(p->'materiales', '[]')) loop
    -- El material del stock se valúa al costo promedio, no al que se tipee
    costo := case when nullif(m->>'material_id', '') is not null then insa.costo_promedio((m->>'material_id')::bigint)
                  else coalesce((m->>'costo_unitario')::numeric, 0) end;
    insert into insa.vale_materiales (vale_id, material_id, descripcion, cantidad, unidad, kg, costo_unitario, es_acero)
    values (v_id, nullif(m->>'material_id', '')::bigint, m->>'descripcion', (m->>'cantidad')::numeric, coalesce(m->>'unidad', 'u'),
            coalesce((m->>'kg')::numeric, 0), coalesce(costo, 0), coalesce((m->>'es_acero')::boolean, false));
  end loop;

  for x in select * from jsonb_array_elements(coalesce(p->'piezas', '[]')) loop
    select * into pz from insa.piezas where id = (x->>'id')::bigint;
    if pz.obra_id is distinct from o.obra_id then raise exception 'La pieza % no es de la obra de la orden', pz.codigo; end if;
    if pz.estado not in ('en_bom', 'en_fabricacion') then raise exception 'La pieza % ya está %', pz.codigo, pz.estado; end if;
    update insa.piezas set estado = 'terminada', vale_id = v_id, orden_id = o.id,
           kg_reales = coalesce(nullif(x->>'kg_reales', '')::numeric, pz.kg_teoricos)
     where id = pz.id;
  end loop;

  if o.estado in ('aprobado', 'programado') then update insa.ordenes set estado = 'en_fabricacion' where id = o.id; end if;
  return v_num;
end $$;

-- ─────────────────────────── Remito / entrega de mercadería ───────────────────────────
alter table insa.remito_items add column material_id bigint references insa.materiales (id);

create or replace function insa.emitir_remito(p jsonb) returns bigint language plpgsql as $$
declare r insa.remitos; i jsonb; dep_obra bigint; pz insa.piezas; tipo_origen insa.tipo_deposito; n int := 0;
begin
  if nullif(p->>'obra_id', '') is null then raise exception 'Elegí la obra destino'; end if;
  select tipo into tipo_origen from insa.depositos where id = (p->>'origen_id')::bigint;
  if tipo_origen is null then raise exception 'Elegí el depósito de origen'; end if;
  select count(*) into n from jsonb_array_elements(coalesce(p->'items', '[]')) x where coalesce(x->>'descripcion', '') <> '';
  if n = 0 then raise exception 'El remito no tiene ítems'; end if;

  insert into insa.remitos (fecha, origen_id, obra_id, orden_id, destinatario, nro_remito_legal, nro_cot, observaciones)
  values (coalesce((p->>'fecha')::date, current_date), (p->>'origen_id')::bigint, (p->>'obra_id')::bigint, nullif(p->>'orden_id', '')::bigint,
          nullif(p->>'destinatario', ''), nullif(p->>'nro_remito_legal', ''), nullif(p->>'nro_cot', ''), nullif(p->>'observaciones', ''))
  returning * into r;
  dep_obra := insa.deposito_de_obra(r.obra_id);

  for i in select * from jsonb_array_elements(p->'items') where coalesce(value->>'descripcion', '') <> '' loop
    insert into insa.remito_items (remito_id, marca, descripcion, cantidad, unidad, kg, material_id)
    values (r.id, nullif(i->>'marca', ''), i->>'descripcion', (i->>'cantidad')::numeric, coalesce(i->>'unidad', 'u'),
            coalesce((i->>'kg')::numeric, 0), nullif(i->>'material_id', '')::bigint);
    -- Material de stock: sale del depósito de origen y entra al de la obra (se imputa a la obra al costo promedio)
    if nullif(i->>'material_id', '') is not null then
      insert into insa.stock_movimientos (fecha, tipo, material_id, origen_id, destino_id, cantidad, obra_id, referencia)
      values (r.fecha, 'transferencia', (i->>'material_id')::bigint, r.origen_id, dep_obra, (i->>'cantidad')::numeric, r.obra_id,
              'Remito ' || lpad(r.numero::text, 6, '0'));
    end if;
    -- Pieza fabricada: tiene que estar terminada y ser de esta obra; pasa a despachada
    select * into pz from insa.piezas where codigo = upper(i->>'marca');
    if pz.id is not null then
      if pz.obra_id <> r.obra_id then raise exception 'La pieza % es de otra obra', pz.codigo; end if;
      if pz.estado <> 'terminada' then raise exception 'La pieza % no está terminada (está %): no se puede despachar', pz.codigo, pz.estado; end if;
      update insa.piezas set estado = 'despachada', remito_id = r.id where id = pz.id;
    end if;
  end loop;
  return r.id;
end $$;

-- ─────────────────────────── Guía de transporte ───────────────────────────
create or replace function insa.registrar_guia(p jsonb) returns int language plpgsql as $$
declare g insa.guias; rid bigint;
begin
  if jsonb_array_length(coalesce(p->'remitos', '[]')) = 0 then
    raise exception 'La guía tiene que llevar al menos un remito: emití el remito primero';
  end if;
  insert into insa.guias (fecha, obra_id, flete_contratado, vehiculo_id, chofer, transportista, km_ida_vuelta, dias_chofer, costo_chofer_dia, peajes, costo_flete_factura, observaciones)
  values (coalesce((p->>'fecha')::date, current_date), (p->>'obra_id')::bigint, coalesce((p->>'flete_contratado')::boolean, false),
          case when coalesce((p->>'flete_contratado')::boolean, false) then null else nullif(p->>'vehiculo_id', '')::bigint end,
          nullif(p->>'chofer', ''), nullif(p->>'transportista', ''), coalesce((p->>'km_ida_vuelta')::numeric, 0),
          case when coalesce((p->>'flete_contratado')::boolean, false) then 0 else coalesce((p->>'dias_chofer')::numeric, 0) end,
          coalesce((p->>'costo_chofer_dia')::numeric, 0), coalesce((p->>'peajes')::numeric, 0),
          case when coalesce((p->>'flete_contratado')::boolean, false) then (p->>'costo_flete_factura')::numeric end,
          nullif(p->>'observaciones', ''))
  returning * into g;
  for rid in select (x)::bigint from jsonb_array_elements_text(p->'remitos') x loop
    if exists (select 1 from insa.remitos where id = rid and estado = 'anulado') then raise exception 'Un remito anulado no puede viajar'; end if;
    insert into insa.guia_remitos (guia_id, remito_id) values (g.id, rid);
  end loop;
  return g.numero;
end $$;

-- ─────────────────────────── Orden de compra y recepción ───────────────────────────
create or replace function insa.crear_oc(p jsonb) returns int language plpgsql as $$
declare v_id bigint; v_num int; it jsonb; n int;
begin
  if nullif(p->>'proveedor_id', '') is null then raise exception 'Elegí el proveedor'; end if;
  select count(*) into n from jsonb_array_elements(coalesce(p->'items', '[]')) x
   where coalesce(x->>'descripcion', '') <> '' and coalesce((x->>'cantidad')::numeric, 0) > 0;
  if n = 0 then raise exception 'La orden de compra no tiene ítems con cantidad'; end if;
  if nullif(p->>'obra_id', '') is null and exists (select 1 from jsonb_array_elements(p->'items') x where nullif(x->>'material_id', '') is null and coalesce(x->>'descripcion', '') <> '') then
    raise exception 'Un ítem que no es material de stock (servicio, alquiler) necesita que la OC esté imputada a una obra';
  end if;
  if p->>'moneda' = 'USD' and nullif(p->>'tc', '') is null then
    -- sin TC pactado se usa el del día de cada recepción
    null;
  end if;
  insert into insa.ordenes_compra (fecha, proveedor_id, obra_id, deposito_id, moneda, tc, fecha_entrega, condicion_pago, observaciones)
  values (coalesce((p->>'fecha')::date, current_date), (p->>'proveedor_id')::bigint, nullif(p->>'obra_id', '')::bigint, nullif(p->>'deposito_id', '')::bigint,
          coalesce(p->>'moneda', 'ARS')::insa.moneda, nullif(p->>'tc', '')::numeric, nullif(p->>'fecha_entrega', '')::date,
          nullif(p->>'condicion_pago', ''), nullif(p->>'observaciones', ''))
  returning id, numero into v_id, v_num;
  for it in select * from jsonb_array_elements(p->'items') where coalesce(value->>'descripcion', '') <> '' and coalesce((value->>'cantidad')::numeric, 0) > 0 loop
    insert into insa.oc_items (oc_id, material_id, descripcion, cantidad, unidad, precio_unitario, rubro)
    values (v_id, nullif(it->>'material_id', '')::bigint, it->>'descripcion', (it->>'cantidad')::numeric, coalesce(it->>'unidad', 'u'),
            coalesce((it->>'precio_unitario')::numeric, 0), coalesce(nullif(it->>'rubro', ''), 'otros')::insa.rubro_costo);
  end loop;
  return v_num;
end $$;

create or replace function insa.recibir_oc(p jsonb) returns bigint language plpgsql as $$
declare v_id bigint; n int;
begin
  if coalesce(p->>'remito_proveedor', '') = '' then raise exception 'Cargá el número de remito del proveedor'; end if;
  if (p->>'fecha')::date > current_date then raise exception 'La fecha de recepción no puede ser futura'; end if;
  select count(*) into n from jsonb_array_elements(coalesce(p->'items', '[]')) x where coalesce((x->>'cantidad')::numeric, 0) > 0;
  if n = 0 then raise exception 'Indicá qué cantidades llegaron'; end if;
  insert into insa.recepciones (oc_id, fecha, deposito_id, remito_proveedor, foto, observaciones)
  values ((p->>'oc_id')::bigint, (p->>'fecha')::date, nullif(p->>'deposito_id', '')::bigint, p->>'remito_proveedor', nullif(p->>'foto', ''), nullif(p->>'observaciones', ''))
  returning id into v_id;
  insert into insa.recepcion_items (recepcion_id, oc_item_id, cantidad)
  select v_id, (x->>'oc_item_id')::bigint, (x->>'cantidad')::numeric
    from jsonb_array_elements(p->'items') x where coalesce((x->>'cantidad')::numeric, 0) > 0;
  return v_id;
end $$;

-- Aprobar: solo una OC en borrador y por otra persona
create or replace function insa.aprobar_oc(p_oc bigint) returns void language plpgsql as $$
declare oc insa.ordenes_compra;
begin
  select * into oc from insa.ordenes_compra where id = p_oc;
  if oc.estado <> 'borrador' then raise exception 'La OC no está en borrador'; end if;
  if oc.creada_por = auth.uid() then raise exception 'oc_quien_carga_no_aprueba'; end if;
  update insa.ordenes_compra set estado = 'aprobada', aprobada_por = auth.uid(), aprobada_en = now() where id = p_oc;
end $$;

-- Una OC no pasa de borrador a aprobada sin aprobador, ni se anula con recepciones
create or replace function insa.validar_estado_oc() returns trigger language plpgsql as $$
begin
  if old.estado = 'borrador' and new.estado in ('enviada', 'parcial', 'recibida') then
    raise exception 'La OC tiene que estar aprobada antes';
  end if;
  if new.estado = 'anulada' and old.estado <> 'anulada' and exists (select 1 from insa.recepciones where oc_id = new.id) then
    raise exception 'La OC ya tiene recepciones: no se puede anular';
  end if;
  if old.estado in ('recibida', 'anulada') and new.estado <> old.estado then
    raise exception 'La OC está % y no cambia de estado', old.estado;
  end if;
  return new;
end $$;
create trigger oc_estado before update of estado on insa.ordenes_compra for each row execute function insa.validar_estado_oc();

-- ─────────────────────────── Gasto de caja: no a futuro ───────────────────────────
create or replace function insa.validar_mov_caja() returns trigger language plpgsql as $$
begin
  if new.fecha > current_date then raise exception 'La fecha no puede ser futura'; end if;
  return new;
end $$;
create trigger caja_mov_valida before insert on insa.caja_movimientos for each row execute function insa.validar_mov_caja();

-- ─────────────────────────── Permisos ───────────────────────────
grant execute on function insa.guardar_parte(jsonb), insa.entregar_fondos(jsonb), insa.registrar_vale(jsonb), insa.emitir_remito(jsonb),
  insa.registrar_guia(jsonb), insa.crear_oc(jsonb), insa.recibir_oc(jsonb), insa.costo_promedio(bigint), insa.deposito_de_obra(bigint) to authenticated;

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

-- ===== seed.sql =====
-- INSA · Datos de demo (FICTICIOS salvo los datos de la empresa y los nombres de obras y clientes).
-- Valores hora, tipo de cambio, montos, empleados y partes son inventados para mostrar el sistema:
-- reemplazarlos por los reales antes de usarlo para decidir.
-- Se puede correr de nuevo: borra y recarga solo los datos del esquema insa (no toca usuarios).

begin;

truncate insa.recepcion_items, insa.recepciones, insa.oc_items, insa.ordenes_compra, insa.proveedores,
         insa.reservas, insa.equipos, insa.stock_movimientos, insa.materiales, insa.vale_materiales, insa.vales_produccion, insa.piezas, insa.guia_remitos, insa.guias, insa.remito_items, insa.remitos, insa.depositos,
         insa.orden_historial, insa.ordenes, insa.caja_movimientos, insa.cajas, insa.parte_perdidas,
         insa.parte_lineas, insa.partes, insa.empleados, insa.costos_obra, insa.obra_etapas,
         insa.presupuesto_items, insa.obras, insa.clientes, insa.vehiculos, insa.tipos_cambio,
         insa.parametros, insa.empresa, insa.auditoria, insa.pieza_historial restart identity cascade;
alter sequence insa.remito_numero_seq restart 1;
alter sequence insa.guia_numero_seq restart 1;
alter sequence insa.vale_numero_seq restart 1;

insert into insa.empresa values
  (1, 'INTERNACIONAL NAVES S.A.', '30-71722365-5', 'Ruta Nacional 14 km 54,5', 'Gualeguaychú, Entre Ríos');

insert into insa.parametros values
  ('cargas_sociales_pct', 45, 'Cargas sociales estimadas sobre jornales (%). Confirmar con el estudio contable'),
  ('fondo_cese_uocra_pct', 12, 'Fondo de cese laboral UOCRA, Ley 22.250 art. 15 (%): 12 el primer año, 8 después. Confirmar vigencia'),
  ('recargo_hora_extra_pct', 50, 'Recargo de horas extra en días hábiles (%)'),
  ('costo_hora_taller', 11500, 'Costo hora de taller con cargas ($/h). Se propone al cargar un vale de producción');

-- Tipo de cambio de referencia (FICTICIO: cargar el BNA vendedor real)
insert into insa.tipos_cambio (fecha, usd_ars)
select d::date, round(1380 + (d::date - date '2026-09-01') * 0.9, 2)
from generate_series(date '2026-09-01', date '2026-12-17', interval '1 day') d
where extract(isodow from d) < 6;

insert into insa.clientes (razon_social) values ('L y H Ingeniería'), ('Satyl');

insert into insa.obras (codigo, nombre, cliente_id, localidad, provincia, km_desde_planta, requiere_cot, estado,
                        moneda_contrato, monto_contrato, tc_contrato, kg_previstos, m2_cubiertos, fecha_inicio, fecha_fin_prevista, notas) values
  ('BER', 'Galpón Berisso (De Vito)', 1, 'Berisso', 'Buenos Aires', 290, true, 'en_curso',
   'USD', 410000, null, 86000, 2400, '2026-10-05', '2027-02-26',
   'Obra conocida también como De Vito. Planos del cliente en AutoCAD 2023: marcas C1–C13, V1–V12, CL1, CL2, T1, T2, sin perfiles ni kg.'),
  ('ZAR', 'Nave Zárate', 2, 'Zárate', 'Buenos Aires', 150, true, 'en_curso',
   'USD', 255000, null, 52000, 1500, '2026-10-26', '2027-01-29', null);

-- Presupuesto base por rubro
insert into insa.presupuesto_items (obra_id, rubro, moneda, monto, tc, fecha, descripcion)
select o.id, r.rubro::insa.rubro_costo, 'USD', r.monto, 1405, '2026-09-28', r.descr
from insa.obras o
join (values
  ('BER','acero',152000,'86 t de chapa y perfiles'), ('BER','fabricacion',64000,'HH de planta'),
  ('BER','montaje',58000,'3 equipos UOCRA'), ('BER','fundaciones',24000,'Bases y pedestales'),
  ('BER','cerramientos',36000,'Chapa trapezoidal techo y laterales'), ('BER','fletes',9000,'≈ 12 viajes desde planta'),
  ('BER','gastos_obra',6000,'Viáticos y gastos menores'), ('BER','indirectos',16000,'Estructura y planta'),
  ('ZAR','acero',92000,'52 t'), ('ZAR','fabricacion',39000,null), ('ZAR','montaje',36000,null),
  ('ZAR','cerramientos',22000,null), ('ZAR','fletes',4500,'≈ 8 viajes'), ('ZAR','gastos_obra',4000,null),
  ('ZAR','indirectos',10000,null)
) r(cod, rubro, monto, descr) on r.cod = o.codigo;

-- Plan por etapas (peso = incidencia en el avance)
insert into insa.obra_etapas (obra_id, orden, etapa, peso, fecha_inicio_plan, fecha_fin_plan, avance_real)
select o.id, e.orden, e.etapa, e.peso, e.ini::date, e.fin::date, e.avance
from insa.obras o join (values
  ('BER',1,'Ingeniería y planos de taller',5,'2026-10-05','2026-10-23',100),
  ('BER',2,'Compra de acero',10,'2026-10-12','2026-11-06',100),
  ('BER',3,'Fabricación',35,'2026-10-26','2027-01-15',62),
  ('BER',4,'Fundaciones (cliente)',5,'2026-11-02','2026-11-27',100),
  ('BER',5,'Montaje de estructura',30,'2026-11-23','2027-02-05',38),
  ('BER',6,'Cerramientos',15,'2027-01-11','2027-02-26',0),
  ('ZAR',1,'Ingeniería y planos de taller',5,'2026-10-26','2026-11-06',100),
  ('ZAR',2,'Compra de acero',10,'2026-11-02','2026-11-20',100),
  ('ZAR',3,'Fabricación',35,'2026-11-16','2026-12-24',85),
  ('ZAR',4,'Montaje de estructura',35,'2026-12-01','2027-01-15',30),
  ('ZAR',5,'Cerramientos',15,'2027-01-04','2027-01-29',0)
) e(cod, orden, etapa, peso, ini, fin, avance) on e.cod = o.codigo;

-- Costos cargados a mano: acero comprado, planta, cerramientos, grúa
insert into insa.costos_obra (obra_id, fecha, rubro, descripcion, proveedor, comprobante, moneda, monto, tc)
select o.id, c.fecha::date, c.rubro::insa.rubro_costo, c.descr, c.prov, c.comp, c.mon::insa.moneda, c.monto, c.tc
from insa.obras o join (values
  ('BER','2026-10-20','acero','Planchas 6,4 a 19 mm F-24, 1ª compra (48 t)','Proveedor de acero A','FC A 0003-00012345','USD',86400,1416),
  ('BER','2026-11-06','acero','Planchas 3,2 a 12,7 mm F-24, 2ª compra (40 t)','Proveedor de acero A','FC A 0003-00012612','USD',71200,1430),
  ('BER','2026-11-30','fabricacion','HH de planta noviembre (corte, armado, soldadura)','Planta INSA','Interno','ARS',41500000,null),
  ('BER','2026-12-01','montaje','Alquiler grúa 30 t, 6 días','Grúas del Litoral','FC A 0001-00004521','ARS',9600000,null),
  ('BER','2026-11-27','indirectos','Prorrateo de indirectos noviembre (por kg fabricado)','INSA','Interno','ARS',6800000,null),
  ('ZAR','2026-11-18','acero','Planchas 4,8 a 15,9 mm F-24 (54 t)','Proveedor de acero B','FC A 0010-00098765','USD',99800,1442),
  ('ZAR','2026-11-30','fabricacion','HH de planta noviembre','Planta INSA','Interno','ARS',29800000,null),
  ('ZAR','2026-11-27','indirectos','Prorrateo de indirectos noviembre','INSA','Interno','ARS',4100000,null)
) c(cod, fecha, rubro, descr, prov, comp, mon, monto, tc) on c.cod = o.codigo;

-- Personal (FICTICIO). Montaje UOCRA; un UOM aparece en un parte para mostrar la alerta de encuadre.
insert into insa.empleados (legajo, nombre, convenio, categoria, valor_hora, lider_cuadrilla, obra_id) values
  ('M-101', 'Ramón Acosta',     'UOCRA', 'Oficial especializado', 8200, true,  1),
  ('M-102', 'Diego Benítez',    'UOCRA', 'Oficial',               7500, false, 1),
  ('M-103', 'Lucas Ferreyra',   'UOCRA', 'Oficial',               7500, false, 1),
  ('M-104', 'Javier Molina',    'UOCRA', 'Medio oficial',         6900, false, 1),
  ('M-105', 'Brian Sosa',       'UOCRA', 'Ayudante',              6300, false, 1),
  ('M-201', 'Néstor Giménez',   'UOCRA', 'Oficial especializado', 8200, true,  2),
  ('M-202', 'Cristian Ledesma', 'UOCRA', 'Oficial',               7500, false, 2),
  ('M-203', 'Matías Romero',    'UOCRA', 'Medio oficial',         6900, false, 2),
  ('M-204', 'Emanuel Ríos',     'UOCRA', 'Ayudante',              6300, false, 2),
  ('M-205', 'Gustavo Paz',      'UOCRA', 'Ayudante',              6300, false, 2),
  ('P-011', 'Hugo Medina',      'UOM',   'Soldador calificado',   7800, false, null),
  ('P-012', 'Sergio Vera',      'UOM',   'Oficial múltiple',      7300, false, null);

-- Partes diarios de días hábiles desde el inicio de montaje hasta ayer
insert into insa.partes (obra_id, fecha, clima, tareas, kg_montados, novedades, estado, cargado_en)
select o.id, d::date,
       case when (extract(doy from d)::int + o.id) % 9 = 0 then 'Lluvia' when (extract(doy from d)::int) % 5 = 0 then 'Viento fuerte' else 'Bueno' end,
       case o.codigo when 'BER' then 'Montaje de pórticos eje ' || (1 + (extract(doy from d)::int % 12)) else 'Montaje de columnas y vigas, sector ' || (1 + (extract(doy from d)::int % 4)) end,
       case when (extract(doy from d)::int + o.id) % 9 = 0 then 0
            else case o.codigo when 'BER' then 1250 + (extract(doy from d)::int % 7) * 110 else 900 + (extract(doy from d)::int % 5) * 95 end end,
       null,
       'borrador'::insa.estado_parte,
       -- algunos partes se cargaron tarde (después del mediodía del día siguiente)
       d::date + case when extract(doy from d)::int % 6 = 0 then interval '2 days 9 hours' else interval '18 hours' end
from insa.obras o
cross join generate_series(date '2026-11-23', current_date - 1, interval '1 day') d
where extract(isodow from d) < 6
  and ((o.codigo = 'BER') or (o.codigo = 'ZAR' and d >= date '2026-12-01'));

-- Las líneas se insertan con el parte abierto; después se cierran (el bloqueo impide editar cerrados)

insert into insa.parte_lineas (parte_id, empleado_id, horas_normales, horas_extra, tarea)
select p.id, e.id, 9, case when extract(isodow from p.fecha) = 5 then 0 when e.lider_cuadrilla then 1 else 0 end,
       case when e.lider_cuadrilla then 'Coordinación del equipo y montaje' else 'Montaje' end
from insa.partes p
join insa.empleados e on e.obra_id = p.obra_id
where not (e.legajo = 'M-105' and extract(doy from p.fecha)::int % 7 = 0);  -- alguna ausencia

-- Un soldador de planta (UOM) fue a obra a reparar: dispara la alerta de encuadre
insert into insa.parte_lineas (parte_id, empleado_id, horas_normales, horas_extra, tarea)
select p.id, e.id, 9, 2, 'Soldadura de reparación en obra'
from insa.partes p join insa.obras o on o.id = p.obra_id, insa.empleados e
where o.codigo = 'BER' and p.fecha = date '2026-12-10' and e.legajo = 'P-011';

-- Horas improductivas: lluvia, material que no llegó, frente no liberado por el cliente
insert into insa.parte_perdidas (parte_id, causa, responsable, horas_hombre, descripcion)
select p.id, 'clima', 'externo', 45, 'Lluvia, se suspende montaje'
from insa.partes p where p.clima = 'Lluvia';
insert into insa.parte_perdidas (parte_id, causa, responsable, horas_hombre, descripcion)
select p.id, 'cliente', 'cliente', 18, 'Frente no liberado: pedestales sin curar en ejes 7–8'
from insa.partes p join insa.obras o on o.id = p.obra_id
where o.codigo = 'BER' and p.fecha in ('2026-12-02', '2026-12-03', '2026-12-09');
insert into insa.parte_perdidas (parte_id, causa, responsable, horas_hombre, descripcion)
select p.id, 'falta_material', 'insa', 27, 'No llegaron las correas del viaje programado'
from insa.partes p join insa.obras o on o.id = p.obra_id
where o.codigo = 'ZAR' and p.fecha = '2026-12-07';
insert into insa.parte_perdidas (parte_id, causa, responsable, horas_hombre, descripcion)
select p.id, 'falta_equipo', 'insa', 10, 'Grúa con falla hidráulica media mañana'
from insa.partes p join insa.obras o on o.id = p.obra_id
where o.codigo = 'BER' and p.fecha = '2026-12-15';

update insa.partes set estado = 'cerrado', cerrado_en = cargado_en + interval '1 day'
 where fecha < current_date - 2;

-- Caja chica de los líderes de cuadrilla
insert into insa.cajas (empleado_id, fondo_fijo)
select id, 600000 from insa.empleados where lider_cuadrilla;

insert into insa.caja_movimientos (caja_id, tipo, fecha, monto, obra_id, rubro, descripcion, comprobante, estado, motivo_rechazo)
select c.id, m.tipo::insa.tipo_mov_caja, m.fecha::date, m.monto, e.obra_id, m.rubro, m.descr, m.comp,
       m.estado::insa.estado_gasto, m.motivo
from insa.cajas c join insa.empleados e on e.id = c.empleado_id
join (values
  ('M-101','entrega','2026-11-20',600000,null,'Fondo fijo inicial',null,'aprobado',null),
  ('M-101','gasto','2026-11-25',84500,'Combustible','Gasoil generador','Ticket YPF 0045-00123','aprobado',null),
  ('M-101','gasto','2026-11-28',132000,'Ferretería','Discos de corte y electrodos','FC B 0002-00004411','aprobado',null),
  ('M-101','gasto','2026-12-03',58000,'Comida','Almuerzo equipo (5 personas)','Ticket 0001-00098','aprobado',null),
  ('M-101','gasto','2026-12-05',41000,'Comida','Cena sin comprobante fiscal','Foto de nota','rechazado','Sin comprobante válido: pedir factura'),
  ('M-101','entrega','2026-12-06',274500,null,'Reposición de fondo',null,'aprobado',null),
  ('M-101','gasto','2026-12-11',96000,'Ferretería','Bulones de anclaje faltantes','FC B 0002-00004590','aprobado',null),
  ('M-101','gasto','2026-12-15',73500,'Combustible','Gasoil generador','Ticket YPF 0045-00188','pendiente',null),
  ('M-101','gasto','2026-12-16',112000,'Alojamiento','Noche extra hotel por lluvia','FC B 0003-00000772','pendiente',null),
  ('M-201','entrega','2026-11-28',600000,null,'Fondo fijo inicial',null,'aprobado',null),
  ('M-201','gasto','2026-12-02',65000,'Combustible','Nafta camioneta','Ticket Shell 0012-00556','aprobado',null),
  ('M-201','gasto','2026-12-09',148000,'Ferretería','Eslingas y grilletes','FC A 0004-00001290','aprobado',null),
  ('M-201','gasto','2026-12-14',52000,'Comida','Almuerzo equipo','Ticket 0002-00311','pendiente',null)
) m(leg, tipo, fecha, monto, rubro, descr, comp, estado, motivo) on m.leg = e.legajo;

-- Órdenes con los estados de la planilla de INSA
insert into insa.ordenes (numero, obra_id, descripcion, area, estado, kg_estimados, fecha_compromiso, motivo_bloqueo)
select m.num, o.id, m.descr, m.area::insa.area_orden, m.estado::insa.estado_orden, m.kg, m.fecha::date, m.motivo
from insa.obras o join (values
  ('OT-0001','BER','Columnas C1–C13 (26 u)','taller','entregado_montaje',24800,'2026-11-20',null),
  ('OT-0002','BER','Vigas V1–V6 (24 u)','taller','entregado_montaje',21600,'2026-12-04',null),
  ('OT-0003','BER','Vigas V7–V12 (24 u)','taller','en_fabricacion',20400,'2026-12-23',null),
  ('OT-0004','BER','Columnas laterales CL1, CL2 y tensores T1, T2','taller','programado',6200,'2027-01-08',null),
  ('OT-0005','BER','Correas y arriostramientos','taller','bloqueado',13000,'2027-01-15','Falta definición del cliente sobre pendiente de techo'),
  ('OT-0006','ZAR','Columnas y vigas sector 1–2','taller','entregado_montaje',22000,'2026-12-05',null),
  ('OT-0007','ZAR','Columnas y vigas sector 3–4','taller','en_control',21000,'2026-12-18',null),
  ('OT-0008','ZAR','Correas y cerramiento lateral','taller','aprobado',9000,'2027-01-05',null)
) m(num, cod, descr, area, estado, kg, fecha, motivo) on m.cod = o.codigo;

-- Depósitos
-- (el depósito de cada obra se crea solo al dar de alta la obra)
insert into insa.depositos (nombre, tipo, obra_id)
select 'Planta Gualeguaychú', 'planta'::insa.tipo_deposito, null::bigint
union all select 'Depósito central', 'central', null;

-- Vehículos propios con costo estándar (FICTICIO: cargar los valores reales cada mes)
insert into insa.vehiculos (patente, descripcion, capacidad_kg, costo_fijo_mensual, km_mensuales, consumo_l_100km, precio_combustible) values
  ('AE123BC', 'Camión semirremolque 12 m', 25000, 4200000, 6000, 38, 1650),
  ('AF456DE', 'Camión con hidrogrúa', 9000, 2600000, 3500, 30, 1650),
  ('AG789FG', 'Camioneta 4x4', 900, 950000, 4000, 12, 1650);

-- Remitos de piezas y guías de viaje
do $$
declare
  v_planta bigint := (select id from insa.depositos where tipo = 'planta');
  v_ber bigint := (select id from insa.obras where codigo = 'BER');
  v_zar bigint := (select id from insa.obras where codigo = 'ZAR');
  r bigint; g bigint;
begin
  -- Berisso: 4 viajes con semirremolque, el último sin remito legal ni COT cargados
  for i in 1..4 loop
    insert into insa.remitos (fecha, origen_id, obra_id, orden_id, estado, nro_remito_legal, nro_cot, recibido_por, fecha_recepcion)
    values (date '2026-11-18' + (i - 1) * 7, v_planta, v_ber,
            (select id from insa.ordenes where numero = case when i <= 2 then 'OT-0001' else 'OT-0002' end),
            (case when i < 4 then 'recibido' else 'emitido' end)::insa.estado_remito,
            case when i < 4 then '0002-0000' || (1180 + i) end,
            case when i < 4 then '1' || lpad((88123400 + i)::text, 11, '0') end,
            case when i < 4 then 'Ramón Acosta' end,
            case when i < 4 then date '2026-11-19' + (i - 1) * 7 end)
    returning id into r;
    insert into insa.remito_items (remito_id, marca, descripcion, cantidad, unidad, kg)
    select r, x.marca, x.descr, x.cant, 'u', x.kg from (values
      (case when i <= 2 then 'C' || (i * 2 - 1) else 'V' || (i * 2 - 5) end, 'Columna/viga alma llena PRS', 4, 5200 + i * 150),
      (case when i <= 2 then 'C' || (i * 2) else 'V' || (i * 2 - 4) end, 'Columna/viga alma llena PRS', 4, 4900 + i * 120),
      ('BUL', 'Bulonería de unión (cajón)', 2, 380)
    ) x(marca, descr, cant, kg);
    insert into insa.guias (fecha, obra_id, vehiculo_id, chofer, km_ida_vuelta, dias_chofer, costo_chofer_dia, peajes)
    values (date '2026-11-18' + (i - 1) * 7, v_ber, (select id from insa.vehiculos where patente = 'AE123BC'),
            'Oscar Leiva', 580, 2, 95000, 21400)
    returning id into g;
    insert into insa.guia_remitos values (g, r);
  end loop;
  update insa.remitos set estado = 'en_viaje' where obra_id = v_ber and estado = 'emitido';

  -- Zárate: 2 viajes propios y 1 flete contratado
  for i in 1..3 loop
    insert into insa.remitos (fecha, origen_id, obra_id, orden_id, estado, nro_remito_legal, nro_cot, recibido_por, fecha_recepcion)
    values (date '2026-11-30' + (i - 1) * 4, v_planta, v_zar, (select id from insa.ordenes where numero = 'OT-0006'),
            'recibido', '0002-0000' || (1200 + i), case when i <> 2 then '1' || lpad((88124500 + i)::text, 11, '0') end,
            'Néstor Giménez', date '2026-11-30' + (i - 1) * 4)
    returning id into r;
    insert into insa.remito_items (remito_id, marca, descripcion, cantidad, unidad, kg)
    values (r, 'S' || i || '-C', 'Columnas sector ' || i, 6, 'u', 5600), (r, 'S' || i || '-V', 'Vigas sector ' || i, 4, 'u', 1700);
    if i = 3 then
      insert into insa.guias (fecha, obra_id, flete_contratado, transportista, km_ida_vuelta, costo_flete_factura, peajes)
      values (date '2026-11-30' + (i - 1) * 4, v_zar, true, 'Transporte Del Río SRL', 300, 1450000, 0) returning id into g;
    else
      insert into insa.guias (fecha, obra_id, vehiculo_id, chofer, km_ida_vuelta, dias_chofer, costo_chofer_dia, peajes)
      values (date '2026-11-30' + (i - 1) * 4, v_zar, (select id from insa.vehiculos where patente = 'AF456DE'),
              'Oscar Leiva', 300, 1, 95000, 10700) returning id into g;
    end if;
    insert into insa.guia_remitos values (g, r);
  end loop;
end $$;

-- Piezas identificadas OBRA-MARCA-NN (etiqueta QR) para Berisso y Zárate
insert into insa.piezas (obra_id, marca, nro, descripcion, perfil, kg_teoricos, kg_reales, estado, fecha_montaje)
select o.id, 'C' || m, n, 'Columna eje ' || m || (case when n = 1 then ' A' else ' B' end), 'PRS 400×200×8/12,7', 950, 950 + (m * 7 % 25) - 12,
       case when m <= 9 then 'montada' when m <= 11 then 'pendiente_montaje' else 'terminada' end::insa.estado_pieza,
       case when m <= 9 then date '2026-11-24' + m * 2 end
from insa.obras o, generate_series(1, 13) m, generate_series(1, 2) n where o.codigo = 'BER';

insert into insa.piezas (obra_id, marca, nro, descripcion, perfil, kg_teoricos, kg_reales, estado, fecha_montaje)
select o.id, 'V' || m, n, 'Viga pórtico eje ' || m || (case when n = 1 then ' izq.' else ' der.' end), 'PRS 500×200×6,4/12,7', 880,
       case when m <= 8 then 880 + (m * 11 % 30) - 15 end,
       case when m <= 4 then 'montada' when m <= 6 then 'pendiente_montaje' when m <= 8 then 'terminada' else 'en_fabricacion' end::insa.estado_pieza,
       case when m <= 4 then date '2026-12-01' + m * 3 end
from insa.obras o, generate_series(1, 12) m, generate_series(1, 2) n where o.codigo = 'BER';

insert into insa.piezas (obra_id, marca, nro, descripcion, perfil, kg_teoricos, estado)
select o.id, x.marca, 1, x.descr, null, x.kg, 'en_bom'
from insa.obras o, (values ('CL1','Columna lateral',420), ('CL2','Columna lateral',420), ('T1','Tensor',85), ('T2','Tensor',85)) x(marca, descr, kg)
where o.codigo = 'BER';

insert into insa.piezas (obra_id, marca, nro, descripcion, perfil, kg_teoricos, kg_reales, estado, fecha_montaje)
select o.id, 'S' || s || 'C', n, 'Columna sector ' || s, 'PRS 350×200×6,4/9,5', 930, case when s <= 3 then 930 + n * 3 end,
       case when s = 1 then 'montada' when s = 2 and n <= 3 then 'montada' when s <= 3 then 'pendiente_montaje' else 'en_fabricacion' end::insa.estado_pieza,
       case when s = 1 or (s = 2 and n <= 3) then date '2026-12-02' + s * 3 + n end
from insa.obras o, generate_series(1, 4) s, generate_series(1, 6) n where o.codigo = 'ZAR';


-- Catálogo de materiales y stock (FICTICIO): planchas por espesor, perfiles y consumibles
insert into insa.materiales (codigo, descripcion, familia, unidad, kg_por_unidad, calidad, stock_minimo) values
  ('PL-064', 'Plancha 6,4 mm 1500×6000', 'chapa', 'u', 452.2, 'F-24', 6),
  ('PL-095', 'Plancha 9,5 mm 1500×6000', 'chapa', 'u', 671.2, 'F-24', 4),
  ('PL-127', 'Plancha 12,7 mm 1500×6000', 'chapa', 'u', 897.3, 'F-24', 4),
  ('PL-159', 'Plancha 15,9 mm 1500×6000', 'chapa', 'u', 1123.4, 'F-24', 2),
  ('REM-CH', 'Remanente de chapa (recortes reutilizables)', 'chapa', 'kg', 1, 'F-24', null),
  ('UPN-160', 'Perfil UPN 160 × 12 m', 'perfil', 'u', 225.6, 'F-24', 4),
  ('BUL-M20', 'Bulón A325 M20×60 con tuerca y arandela', 'bulon', 'u', 0.32, 'A325', 500),
  ('MIG-12', 'Alambre MIG 1,2 mm (rollo 15 kg)', 'consumible', 'u', 15, null, 10),
  ('GAS-ARC', 'Gas Ar/CO2 (tubo)', 'consumible', 'u', null, null, 4),
  ('DIS-115', 'Disco de corte 115 mm', 'consumible', 'u', null, null, 50),
  ('ANT-GR', 'Antióxido gris (lata 20 l)', 'pintura', 'u', null, null, 6);

insert into insa.stock_movimientos (fecha, tipo, material_id, destino_id, cantidad, costo_unitario, referencia)
select x.fecha::date, 'ingreso', m.id, d.id, x.cant, x.costo, x.ref
from (values
  ('2026-12-02','PL-064',14,1198000,'Remito prov. A 0005-00031250','Planta Gualeguaychú'),
  ('2026-12-02','PL-095',10,1812000,'Remito prov. A 0005-00031250','Planta Gualeguaychú'),
  ('2026-12-02','PL-127',8,2423000,'Remito prov. A 0005-00031250','Planta Gualeguaychú'),
  ('2026-12-09','PL-159',3,3033000,'Remito prov. B 0002-00008841','Planta Gualeguaychú'),
  ('2026-12-01','REM-CH',1850,1350,'Inventario inicial de recortes','Planta Gualeguaychú'),
  ('2026-12-01','UPN-160',6,610000,'Remito prov. A 0005-00031101','Depósito central'),
  ('2026-12-01','BUL-M20',1200,1450,'Remito bulonera 0001-00002231','Depósito central'),
  ('2026-12-01','MIG-12',24,68000,'FC A 0003-00007712','Planta Gualeguaychú'),
  ('2026-12-01','GAS-ARC',8,54000,'FC A 0007-00001290','Planta Gualeguaychú'),
  ('2026-12-01','DIS-115',120,3900,'FC B 0002-00004411','Planta Gualeguaychú'),
  ('2026-12-01','ANT-GR',10,98000,'FC A 0004-00002201','Depósito central')
) x(fecha, cod, cant, costo, ref, dep)
join insa.materiales m on m.codigo = x.cod
join insa.depositos d on d.nombre = x.dep;

-- Bulones y pintura enviados a obra Berisso
insert into insa.stock_movimientos (fecha, tipo, material_id, origen_id, destino_id, cantidad, referencia)
select '2026-12-04', 'transferencia', m.id, (select id from insa.depositos where nombre = 'Depósito central'),
       (select id from insa.depositos where nombre = 'Obra Galpón Berisso (De Vito)'), x.cant, 'Remito interno 000002'
from (values ('BUL-M20', 400), ('ANT-GR', 3)) x(cod, cant) join insa.materiales m on m.codigo = x.cod;

-- Vales de producción de diciembre (material consumido, horas de taller, piezas terminadas)
do $$
declare v bigint;
begin
  insert into insa.vales_produccion (fecha, orden_id, responsable, horas_taller, costo_hora_taller, observaciones)
  values ('2026-12-14', (select id from insa.ordenes where numero = 'OT-0003'), 'Hugo Medina', 96, 11500, 'Vigas V7 y V8')
  returning id into v;
  insert into insa.vale_materiales (vale_id, material_id, descripcion, cantidad, unidad, kg, costo_unitario, es_acero) values
    (v, (select id from insa.materiales where codigo = 'PL-127'), 'Plancha 12,7 mm F-24 (alas)', 3, 'u', 2692, 2423000, true),
    (v, (select id from insa.materiales where codigo = 'PL-064'), 'Plancha 6,4 mm F-24 (almas)', 4, 'u', 1809, 1198000, true),
    (v, (select id from insa.materiales where codigo = 'MIG-12'), 'Alambre MIG 1,2 mm', 3, 'u', 0, 68000, false),
    (v, (select id from insa.materiales where codigo = 'GAS-ARC'), 'Gas mezcla Ar/CO2', 2, 'u', 0, 54000, false);
  update insa.piezas set vale_id = v, orden_id = (select id from insa.ordenes where numero = 'OT-0003')
   where codigo in ('BER-V7-01','BER-V7-02','BER-V8-01','BER-V8-02');

  insert into insa.vales_produccion (fecha, orden_id, responsable, horas_taller, costo_hora_taller, observaciones)
  values ('2026-12-16', (select id from insa.ordenes where numero = 'OT-0007'), 'Sergio Vera', 120, 11500, 'Columnas sector 3')
  returning id into v;
  insert into insa.vale_materiales (vale_id, material_id, descripcion, cantidad, unidad, kg, costo_unitario, es_acero) values
    (v, (select id from insa.materiales where codigo = 'PL-095'), 'Plancha 9,5 mm F-24', 5, 'u', 3356, 1812000, true),
    (v, (select id from insa.materiales where codigo = 'PL-064'), 'Plancha 6,4 mm F-24', 5, 'u', 2261, 1198000, true),
    (v, (select id from insa.materiales where codigo = 'DIS-115'), 'Discos de corte 115 mm', 20, 'u', 0, 3900, false);
  update insa.piezas set vale_id = v where codigo like 'ZAR-S3C-%';
end $$;

-- Una entrega de mercadería a una persona (consumibles al líder de cuadrilla)
update insa.remitos set destinatario = 'Ramón Acosta (líder de cuadrilla)'
 where id = (select min(id) from insa.remitos where obra_id = (select id from insa.obras where codigo = 'BER'));

-- Ubicación de vehículos, equipos y agenda (FICTICIO)
update insa.vehiculos set ubicacion = 'Planta Gualeguaychú' where patente = 'AE123BC';
update insa.vehiculos set ubicacion_obra_id = (select id from insa.obras where codigo = 'ZAR') where patente = 'AF456DE';
update insa.vehiculos set ubicacion_obra_id = (select id from insa.obras where codigo = 'BER') where patente = 'AG789FG';

insert into insa.equipos (codigo, descripcion, tipo, propio, proveedor, costo_diario, ubicacion_obra_id, ubicacion) values
  ('ELV-01', 'Elevador de personas articulado 16 m', 'elevador', true, null, 95000, (select id from insa.obras where codigo = 'BER'), null),
  ('ELV-02', 'Elevador de personas tijera 12 m', 'elevador', true, null, 70000, null, 'Planta Gualeguaychú'),
  ('MAN-01', 'Manipulador telescópico 4 t / 17 m', 'manipulador', true, null, 160000, (select id from insa.obras where codigo = 'ZAR'), null),
  ('GEN-01', 'Grupo electrógeno 30 kVA', 'generador', true, null, 25000, (select id from insa.obras where codigo = 'BER'), null),
  ('GRU-30', 'Grúa 30 t con operador', 'grua', false, 'Grúas del Litoral', 1600000, null, 'Proveedor');

insert into insa.reservas (equipo_id, vehiculo_id, obra_id, desde, hasta, nota)
select e.id, v.id, o.id, x.desde::date, x.hasta::date, x.nota
from (values
  ('ELV-01', null, 'BER', '2026-11-23', '2027-01-29', 'Montaje de pórticos'),
  ('MAN-01', null, 'ZAR', '2026-12-01', '2027-01-15', 'Montaje sectores 1 a 4'),
  ('ELV-02', null, 'ZAR', '2027-01-04', '2027-01-29', 'Cerramientos'),
  ('GEN-01', null, 'BER', '2026-11-23', '2027-02-26', null),
  ('GRU-30', null, 'BER', '2026-12-28', '2027-01-02', 'Izaje vigas V7 a V12'),
  (null, 'AE123BC', 'BER', '2026-12-21', '2026-12-22', 'Viaje con vigas V7 a V8'),
  (null, 'AF456DE', 'ZAR', '2026-12-15', '2026-12-19', 'Apoyo en obra con hidrogrúa')
) x(eq, pat, obra, desde, hasta, nota)
left join insa.equipos e on e.codigo = x.eq
left join insa.vehiculos v on v.patente = x.pat
join insa.obras o on o.codigo = x.obra;

-- Compras (FICTICIO): proveedores, órdenes de compra y recepciones
insert into insa.proveedores (razon_social, rubro, contacto, condicion_pago) values
  ('Acerera Demo A S.A.', 'Planchas y perfiles', 'Ventas', 'Cheque 30 días'),
  ('Bulonera Demo B S.R.L.', 'Bulonería', 'Mostrador', 'Contado'),
  ('Alquileres Demo C S.A.', 'Alquiler de equipos', 'Comercial', '30 días');

do $$
declare
  v_planta bigint := (select id from insa.depositos where tipo = 'planta');
  v_dep_zar bigint := (select d.id from insa.depositos d join insa.obras o on o.id = d.obra_id where o.codigo = 'ZAR');
  v_ber bigint := (select id from insa.obras where codigo = 'BER');
  v_zar bigint := (select id from insa.obras where codigo = 'ZAR');
  oc bigint; r bigint;
begin
  -- OC 1: planchas para stock de planta, aprobada y recibida en dos entregas
  insert into insa.ordenes_compra (fecha, proveedor_id, deposito_id, moneda, fecha_entrega, condicion_pago, observaciones)
  values ('2026-12-09', (select id from insa.proveedores where razon_social like 'Acerera%'), v_planta, 'ARS', '2026-12-16', 'Cheque 30 días', 'Reposición de planchas')
  returning id into oc;
  insert into insa.oc_items (oc_id, material_id, descripcion, cantidad, unidad, precio_unitario) values
    (oc, (select id from insa.materiales where codigo = 'PL-095'), 'Plancha 9,5 mm 1500×6000 F-24', 6, 'u', 1835000),
    (oc, (select id from insa.materiales where codigo = 'PL-127'), 'Plancha 12,7 mm 1500×6000 F-24', 4, 'u', 2450000);
  update insa.ordenes_compra set estado = 'aprobada', aprobada_en = '2026-12-09' where id = oc;
  insert into insa.recepciones (oc_id, fecha, deposito_id, remito_proveedor) values (oc, '2026-12-12', v_planta, 'R 0003-00011872') returning id into r;
  insert into insa.recepcion_items (recepcion_id, oc_item_id, cantidad)
    select r, id, case when descripcion like 'Plancha 9,5%' then 6 else 2 end from insa.oc_items where oc_id = oc;
  insert into insa.recepciones (oc_id, fecha, deposito_id, remito_proveedor) values (oc, '2026-12-16', v_planta, 'R 0003-00011940') returning id into r;
  insert into insa.recepcion_items (recepcion_id, oc_item_id, cantidad)
    select r, id, 2 from insa.oc_items where oc_id = oc and descripcion like 'Plancha 12,7%';

  -- OC 2: bulones directo al depósito de la obra Zárate, aprobada y atrasada (sin recibir)
  insert into insa.ordenes_compra (fecha, proveedor_id, obra_id, deposito_id, moneda, fecha_entrega, condicion_pago)
  values ('2026-12-10', (select id from insa.proveedores where razon_social like 'Bulonera%'), v_zar, v_dep_zar, 'ARS', '2026-12-15', 'Contado')
  returning id into oc;
  insert into insa.oc_items (oc_id, material_id, descripcion, cantidad, unidad, precio_unitario) values
    (oc, (select id from insa.materiales where codigo = 'BUL-M20'), 'Bulón A325 M20×60 con tuerca y arandela', 600, 'u', 2950);
  update insa.ordenes_compra set estado = 'aprobada', aprobada_en = '2026-12-10' where id = oc;
  update insa.ordenes_compra set estado = 'enviada' where id = oc;

  -- OC 3: alquiler de manipulador para Berisso (servicio en USD: va a costo de obra al recibir)
  insert into insa.ordenes_compra (fecha, proveedor_id, obra_id, moneda, tc, fecha_entrega, condicion_pago, observaciones)
  values ('2026-12-01', (select id from insa.proveedores where razon_social like 'Alquileres%'), v_ber, 'USD', 1380, '2026-12-01', '30 días', 'Alquiler mensual')
  returning id into oc;
  insert into insa.oc_items (oc_id, descripcion, cantidad, unidad, precio_unitario, rubro) values
    (oc, 'Alquiler manipulador telescópico 4 t (semana)', 4, 'semana', 850, 'montaje');
  update insa.ordenes_compra set estado = 'aprobada', aprobada_en = '2026-12-01' where id = oc;
  insert into insa.recepciones (oc_id, fecha, remito_proveedor, observaciones) values (oc, '2026-12-15', 'Parte de alquiler 1', 'Dos semanas cumplidas') returning id into r;
  insert into insa.recepcion_items (recepcion_id, oc_item_id, cantidad) select r, id, 2 from insa.oc_items where oc_id = oc;

  -- OC 4: borrador pendiente de aprobación
  insert into insa.ordenes_compra (fecha, proveedor_id, deposito_id, moneda, fecha_entrega, observaciones)
  values ('2026-12-17', (select id from insa.proveedores where razon_social like 'Acerera%'), v_planta, 'ARS', '2026-12-23', 'Consumibles de soldadura')
  returning id into oc;
  insert into insa.oc_items (oc_id, material_id, descripcion, cantidad, unidad, precio_unitario) values
    (oc, (select id from insa.materiales where codigo = 'MIG-12'), 'Alambre MIG 1,2 mm (rollo 15 kg)', 12, 'u', 69500),
    (oc, (select id from insa.materiales where codigo = 'GAS-ARC'), 'Gas Ar/CO2 (tubo)', 6, 'u', 55000);
end $$;

commit;
