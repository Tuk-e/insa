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

