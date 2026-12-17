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
