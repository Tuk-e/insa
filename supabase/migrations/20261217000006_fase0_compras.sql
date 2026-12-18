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
