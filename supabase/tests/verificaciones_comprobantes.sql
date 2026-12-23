-- Prueba de la lógica de cada comprobante, como usuarios reales (Coordinación carga, Alberto aprueba)
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000c1', 'coord@demo'), ('00000000-0000-0000-0000-0000000000a1', 'alberto@demo') on conflict do nothing;
insert into insa.perfiles (id, nombre, roles) values
  ('00000000-0000-0000-0000-0000000000c1', 'Coordinación (prueba)', '{coordinacion}'),
  ('00000000-0000-0000-0000-0000000000a1', 'Alberto (prueba)', '{administracion,supervisor}') on conflict do nothing;

set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';

create temp table if not exists esperado_falla (caso text, ok boolean);

-- Ejecuta una sentencia que tiene que fallar; si no falla, la prueba se cae
create or replace function pg_temp.debe_fallar(caso text, sql text, contiene text) returns void language plpgsql as $$
begin
  begin
    execute sql;
  exception when others then
    if position(contiene in sqlerrm) = 0 then raise exception '[%] falló con otro mensaje: %', caso, sqlerrm; end if;
    return;
  end;
  raise exception '[%] tenía que fallar y pasó', caso;
end $$;

do $$
declare
  ber bigint := (select id from insa.obras where codigo = 'BER');
  zar bigint := (select id from insa.obras where codigo = 'ZAR');
  planta bigint := (select id from insa.depositos where tipo = 'planta');
  emp_sin_caja bigint := (select e.id from insa.empleados e where e.activo and not exists (select 1 from insa.cajas c where c.empleado_id = e.id) order by e.id limit 1);
  ot bigint; ot_pend bigint; pz bigint; pz2 text; v int; n bigint; antes numeric; despues numeric; caja bigint; parte bigint;
begin
  -- PARTE DIARIO
  perform pg_temp.debe_fallar('parte futuro', format($q$select insa.guardar_parte('{"obra_id":%s,"fecha":"%s","lineas":[]}')$q$, ber, current_date + 1), 'futura');
  perform pg_temp.debe_fallar('parte pérdidas > horas', format($q$select insa.guardar_parte('{"obra_id":%s,"fecha":"2026-12-20","lineas":[{"empleado_id":%s,"horas_normales":8}],"perdidas":[{"causa":"clima","responsable":"externo","horas_hombre":20}]}')$q$, zar, (select id from insa.empleados where convenio = 'UOCRA' limit 1)), 'no pueden superar');
  parte := insa.guardar_parte(format('{"obra_id":%s,"fecha":"2026-12-20","clima":"Lluvia","lineas":[{"empleado_id":%s,"horas_normales":8}],"perdidas":[{"causa":"clima","responsable":"externo","horas_hombre":4}]}', zar, (select id from insa.empleados where convenio = 'UOCRA' limit 1))::jsonb);
  if (select count(*) from insa.parte_lineas where parte_id = parte) <> 1 then raise exception 'parte sin líneas'; end if;
  perform pg_temp.debe_fallar('cierra quien carga', format('select insa.cerrar_parte(%s)', parte), 'quien_carga_no_cierra');

  -- ENTREGA DE FONDOS
  perform pg_temp.debe_fallar('entrega sin destinatario', $q$select insa.entregar_fondos('{"fecha":"2026-12-20","monto":1000}')$q$, 'a quién');
  perform pg_temp.debe_fallar('devolución sin caja', format($q$select insa.entregar_fondos('{"empleado_id":%s,"tipo":"devolucion","fecha":"2026-12-20","monto":1000}')$q$, emp_sin_caja), 'no tiene caja');
  caja := insa.entregar_fondos(format('{"empleado_id":%s,"fecha":"2026-12-20","monto":150000}', emp_sin_caja)::jsonb);
  if (select fondo_fijo from insa.cajas where id = caja) <> 150000 then raise exception 'caja nueva sin fondo fijo'; end if;
  if (select saldo from insa.v_cajas where id = caja) <> 150000 then raise exception 'entrega no suma al saldo'; end if;
  perform pg_temp.debe_fallar('devuelve más que el saldo', format($q$select insa.entregar_fondos('{"empleado_id":%s,"tipo":"devolucion","fecha":"2026-12-20","monto":999999}')$q$, emp_sin_caja), 'su saldo');
  perform pg_temp.debe_fallar('gasto sin obra', format($q$insert into insa.caja_movimientos (caja_id, tipo, fecha, monto) values (%s, 'gasto', '2026-12-20', 100)$q$, caja), 'check');

  -- VALE DE PRODUCCIÓN
  select id into ot from insa.ordenes where estado in ('aprobado', 'programado', 'en_fabricacion') and obra_id = ber order by id limit 1;
  insert into insa.ordenes (numero, obra_id, descripcion) values ('OT-PRUEBA', ber, 'Orden sin aprobar') returning id into ot_pend;
  if ot_pend is not null then
    perform pg_temp.debe_fallar('vale con orden sin aprobar', format($q$select insa.registrar_vale('{"orden_id":%s,"fecha":"2026-12-20","horas_taller":2}')$q$, ot_pend), 'solo se fabrica');
  end if;
  perform pg_temp.debe_fallar('vale vacío', format($q$select insa.registrar_vale('{"orden_id":%s,"fecha":"2026-12-20"}')$q$, ot), 'vacío');
  n := (select count(*) from insa.vales_produccion);
  perform pg_temp.debe_fallar('vale sin stock', format($q$select insa.registrar_vale('{"orden_id":%s,"fecha":"2026-12-20","materiales":[{"material_id":%s,"descripcion":"x","cantidad":99999}]}')$q$, ot, (select id from insa.materiales where codigo = 'PL-064')), 'Stock insuficiente');
  if (select count(*) from insa.vales_produccion) <> n then raise exception 'el vale fallido dejó la cabecera grabada'; end if;
  v := insa.registrar_vale(format('{"orden_id":%s,"fecha":"2026-12-20","horas_taller":3,"materiales":[{"material_id":%s,"descripcion":"Disco","cantidad":2,"costo_unitario":1}]}', ot, (select id from insa.materiales where codigo = 'DIS-115'))::jsonb);
  if (select costo_unitario from insa.vale_materiales m join insa.vales_produccion x on x.id = m.vale_id where x.numero = v) <> insa.costo_promedio((select id from insa.materiales where codigo = 'DIS-115')) then
    raise exception 'el vale no valuó el material al costo promedio';
  end if;

  -- REMITO / ENTREGA DE MERCADERÍA
  perform pg_temp.debe_fallar('remito vacío', format($q$select insa.emitir_remito('{"obra_id":%s,"origen_id":%s,"items":[]}')$q$, ber, planta), 'no tiene ítems');
  select coalesce(sum(cantidad), 0) into antes from insa.v_stock where deposito_id = insa.deposito_de_obra(ber) and codigo = 'MIG-12';
  n := insa.emitir_remito(format('{"obra_id":%s,"origen_id":%s,"destinatario":"Capataz","items":[{"descripcion":"Alambre MIG","cantidad":1,"material_id":%s}]}', ber, planta, (select id from insa.materiales where codigo = 'MIG-12'))::jsonb);
  select coalesce(sum(cantidad), 0) into despues from insa.v_stock where deposito_id = insa.deposito_de_obra(ber) and codigo = 'MIG-12';
  if despues - antes <> 1 then raise exception 'la entrega de material no pasó al depósito de la obra'; end if;
  select codigo into pz2 from insa.piezas where obra_id = ber and estado = 'en_bom' limit 1;
  if pz2 is not null then
    perform pg_temp.debe_fallar('despachar pieza sin terminar', format($q$select insa.emitir_remito('{"obra_id":%s,"origen_id":%s,"items":[{"marca":"%s","descripcion":"pieza","cantidad":1}]}')$q$, ber, planta, pz2), 'no está terminada');
  end if;

  -- GUÍA DE TRANSPORTE
  perform pg_temp.debe_fallar('guía sin remitos', format($q$select insa.registrar_guia('{"obra_id":%s,"vehiculo_id":%s,"remitos":[]}')$q$, ber, (select min(id) from insa.vehiculos)), 'al menos un remito');
  perform pg_temp.debe_fallar('guía con remito de otra obra', format($q$select insa.registrar_guia('{"obra_id":%s,"vehiculo_id":%s,"remitos":[%s]}')$q$, zar, (select min(id) from insa.vehiculos), n), 'otra obra');
  perform insa.registrar_guia(format('{"obra_id":%s,"vehiculo_id":%s,"km_ida_vuelta":200,"remitos":[%s]}', ber, (select min(id) from insa.vehiculos), n)::jsonb);
  if (select estado from insa.remitos where id = n) <> 'en_viaje' then raise exception 'el remito no pasó a en viaje'; end if;

  -- ORDEN DE COMPRA
  perform pg_temp.debe_fallar('OC sin ítems', format($q$select insa.crear_oc('{"proveedor_id":%s,"items":[]}')$q$, (select min(id) from insa.proveedores)), 'no tiene ítems');
  perform pg_temp.debe_fallar('OC de servicio sin obra', format($q$select insa.crear_oc('{"proveedor_id":%s,"items":[{"descripcion":"Alquiler","cantidad":1,"precio_unitario":10}]}')$q$, (select min(id) from insa.proveedores)), 'imputada a una obra');
  v := insa.crear_oc(format('{"proveedor_id":%s,"deposito_id":%s,"items":[{"material_id":%s,"descripcion":"MIG","cantidad":5,"precio_unitario":70000}]}', (select min(id) from insa.proveedores), planta, (select id from insa.materiales where codigo = 'MIG-12'))::jsonb);
  n := (select id from insa.ordenes_compra where numero = v);
  perform pg_temp.debe_fallar('OC enviada sin aprobar', format($q$update insa.ordenes_compra set estado = 'enviada' where id = %s$q$, n), 'aprobada antes');
  perform pg_temp.debe_fallar('aprueba quien carga', format('select insa.aprobar_oc(%s)', n), 'oc_quien_carga_no_aprueba');
  perform pg_temp.debe_fallar('recibir sin aprobar', format($q$select insa.recibir_oc('{"oc_id":%s,"fecha":"2026-12-20","remito_proveedor":"R1","items":[{"oc_item_id":%s,"cantidad":1}]}')$q$, n, (select id from insa.oc_items where oc_id = n)), 'solo se recibe una OC aprobada');
end $$;

-- Alberto aprueba lo que cargó Coordinación
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
do $$
declare n bigint := (select max(id) from insa.ordenes_compra); parte bigint := (select max(id) from insa.partes); r bigint;
begin
  perform insa.aprobar_oc(n);
  perform insa.cerrar_parte(parte);
  perform pg_temp.debe_fallar('recibir sin remito del proveedor', format($q$select insa.recibir_oc('{"oc_id":%s,"fecha":"2026-12-20","items":[{"oc_item_id":%s,"cantidad":1}]}')$q$, n, (select id from insa.oc_items where oc_id = n)), 'remito del proveedor');
  perform pg_temp.debe_fallar('recibir de más', format($q$select insa.recibir_oc('{"oc_id":%s,"fecha":"2026-12-20","remito_proveedor":"R1","items":[{"oc_item_id":%s,"cantidad":6}]}')$q$, n, (select id from insa.oc_items where oc_id = n)), 'más unidades');
  r := insa.recibir_oc(format('{"oc_id":%s,"fecha":"2026-12-20","remito_proveedor":"R1","items":[{"oc_item_id":%s,"cantidad":2}]}', n, (select id from insa.oc_items where oc_id = n))::jsonb);
  if (select estado from insa.ordenes_compra where id = n) <> 'parcial' then raise exception 'la OC no quedó parcial'; end if;
  perform pg_temp.debe_fallar('anular OC con recepciones', format($q$update insa.ordenes_compra set estado = 'anulada' where id = %s$q$, n), 'no se puede anular');
  perform pg_temp.debe_fallar('editar parte cerrado', format($q$select insa.guardar_parte('{"id":%s,"obra_id":1,"fecha":"2026-12-20","lineas":[]}')$q$, parte), 'cerrado');
  raise notice 'Verificación de comprobantes OK';
end $$;
reset role;

-- Impresiones: la primera es ORIGINAL (1), la segunda DUPLICADO (2); se anula la propia dentro de 15 minutos y vuelve a 1
set role authenticated;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000c1';
do $$
declare r bigint := (select max(id) from insa.remitos); c int;
begin
  c := insa.registrar_impresion('remito', r); if c <> 1 then raise exception 'primera impresión no es original: %', c; end if;
  c := insa.registrar_impresion('remito', r); if c <> 2 then raise exception 'segunda impresión no es duplicado: %', c; end if;
  perform insa.anular_impresion('remito', r);
  c := insa.registrar_impresion('remito', r); if c <> 2 then raise exception 'tras anular la 2 debería volver a ser 2: %', c; end if;
end $$;
set request.jwt.claim.sub = '00000000-0000-0000-0000-0000000000a1';
do $$
begin
  perform pg_temp.debe_fallar('anula la impresión de otro', format($q$select insa.anular_impresion('remito', %s)$q$, (select max(id) from insa.remitos)), 'Solo quien imprimió');
  raise notice 'Verificación de impresiones OK';
end $$;
reset role;
