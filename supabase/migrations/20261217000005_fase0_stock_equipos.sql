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
