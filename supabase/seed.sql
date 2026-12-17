-- INSA · Datos de demo (FICTICIOS salvo los datos de la empresa y los nombres de obras y clientes).
-- Valores hora, tipo de cambio, montos, empleados y partes son inventados para mostrar el sistema:
-- reemplazarlos por los reales antes de usarlo para decidir.
-- Se puede correr de nuevo: borra y recarga solo los datos del esquema insa (no toca usuarios).

begin;

truncate insa.piezas, insa.guia_remitos, insa.guias, insa.remito_items, insa.remitos, insa.depositos,
         insa.orden_historial, insa.ordenes, insa.caja_movimientos, insa.cajas, insa.parte_perdidas,
         insa.parte_lineas, insa.partes, insa.empleados, insa.costos_obra, insa.obra_etapas,
         insa.presupuesto_items, insa.obras, insa.clientes, insa.vehiculos, insa.tipos_cambio,
         insa.parametros, insa.empresa, insa.auditoria, insa.pieza_historial restart identity cascade;
alter sequence insa.remito_numero_seq restart 1;
alter sequence insa.guia_numero_seq restart 1;

insert into insa.empresa values
  (1, 'INTERNACIONAL NAVES S.A.', '30-71722365-5', 'Ruta Nacional 14 km 54,5', 'Gualeguaychú, Entre Ríos');

insert into insa.parametros values
  ('cargas_sociales_pct', 45, 'Cargas sociales estimadas sobre jornales (%). Confirmar con el estudio contable'),
  ('fondo_cese_uocra_pct', 12, 'Fondo de cese laboral UOCRA, Ley 22.250 art. 15 (%): 12 el primer año, 8 después. Confirmar vigencia'),
  ('recargo_hora_extra_pct', 50, 'Recargo de horas extra en días hábiles (%)');

-- Tipo de cambio de referencia (FICTICIO: cargar el BNA vendedor real)
insert into insa.tipos_cambio (fecha, usd_ars)
select d::date, round(1380 + (d::date - date '2026-09-01') * 0.9, 2)
from generate_series(date '2026-09-01', date '2026-12-17', interval '1 day') d
where extract(isodow from d) < 6;

insert into insa.clientes (razon_social) values ('L y H Ingeniería'), ('Satyl'), ('De Vito');

insert into insa.obras (codigo, nombre, cliente_id, localidad, provincia, km_desde_planta, requiere_cot, estado,
                        moneda_contrato, monto_contrato, tc_contrato, kg_previstos, m2_cubiertos, fecha_inicio, fecha_fin_prevista, notas) values
  ('BER', 'Galpón Berisso', 1, 'Berisso', 'Buenos Aires', 290, true, 'en_curso',
   'USD', 410000, null, 86000, 2400, '2026-10-05', '2027-02-26',
   'Planos del cliente en AutoCAD 2023: marcas C1–C13, V1–V12, CL1, CL2, T1, T2, sin perfiles ni kg.'),
  ('ZAR', 'Nave Zárate', 2, 'Zárate', 'Buenos Aires', 150, true, 'en_curso',
   'USD', 255000, null, 52000, 1500, '2026-10-26', '2027-01-29', null),
  ('DVT', 'Obra De Vito', 3, 'A confirmar', 'A confirmar', null, true, 'adjudicada',
   'ARS', 340000000, 1450, 60000, 1800, '2026-12-14', '2027-04-16',
   'Contrato en pesos con fórmula de ajuste (a cargar). Ubicación a confirmar.');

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

insert into insa.presupuesto_items (obra_id, rubro, moneda, monto, fecha, descripcion)
select o.id, r.rubro::insa.rubro_costo, 'ARS', r.monto, '2026-12-01', null
from insa.obras o join (values
  ('acero', 128000000), ('fabricacion', 55000000), ('montaje', 48000000), ('fundaciones', 21000000),
  ('cerramientos', 30000000), ('fletes', 7000000), ('gastos_obra', 5000000), ('indirectos', 14000000)
) r(rubro, monto) on o.codigo = 'DVT';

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
  ('ZAR',5,'Cerramientos',15,'2027-01-04','2027-01-29',0),
  ('DVT',1,'Ingeniería y planos de taller',5,'2026-12-14','2027-01-08',20),
  ('DVT',2,'Compra de acero',10,'2026-12-21','2027-01-22',0),
  ('DVT',3,'Fabricación',35,'2027-01-11','2027-03-05',0),
  ('DVT',4,'Montaje de estructura',35,'2027-02-15','2027-04-02',0),
  ('DVT',5,'Cerramientos',15,'2027-03-22','2027-04-16',0)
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
  ('OT-0008','ZAR','Correas y cerramiento lateral','taller','aprobado',9000,'2027-01-05',null),
  ('OT-0009','DVT','Planos de taller y listado de piezas','tecnica','pendiente_aprobacion',null,'2027-01-08',null)
) m(num, cod, descr, area, estado, kg, fecha, motivo) on m.cod = o.codigo;

-- Depósitos
insert into insa.depositos (nombre, tipo, obra_id)
select 'Planta Gualeguaychú', 'planta'::insa.tipo_deposito, null::bigint
union all select 'Depósito central', 'central', null
union all select 'Obra ' || nombre, 'obra', id from insa.obras;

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

commit;
