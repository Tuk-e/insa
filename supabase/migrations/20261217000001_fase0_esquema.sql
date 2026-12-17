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
