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
