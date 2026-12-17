-- Verificaciones de reglas de negocio sobre los datos de demo. Cada bloque falla con un mensaje si algo no cumple.
do $$
declare v numeric; n int;
begin
  -- 1. El costo improductivo sale del rubro montaje: montaje + improductivo = costo total de mano de obra
  select abs(sum(costo_mo) - (select sum(monto_ars) from insa.v_costos_reales where origen = 'Parte diario'))
    into v from insa.v_parte_costos;
  if v > 1 then raise exception 'Mano de obra contada dos veces o perdida: diferencia %', v; end if;

  -- 2. Caja chica: saldo = entregado - aprobados - devoluciones; a reponer = fondo fijo - saldo
  select count(*) into n from insa.v_cajas
   where saldo <> entregado - gastos_aprobados - devuelto or a_reponer <> greatest(fondo_fijo - saldo, 0);
  if n > 0 then raise exception 'Saldo de caja mal calculado en % cajas', n; end if;

  -- 3. Toda guía propia cuesta km × costo/km + chofer + peajes
  select count(*) into n from insa.v_guias g join insa.vehiculos ve on ve.id = g.vehiculo_id
   where abs(g.costo_viaje - (g.km_ida_vuelta * insa.costo_km_vehiculo(ve) + g.dias_chofer * g.costo_chofer_dia + g.peajes)) > 0.01;
  if n > 0 then raise exception 'Costo de viaje mal calculado en % guías', n; end if;

  -- 4. Los remitos sin remito legal o COT que ya viajaron generan alerta
  select count(*) into n from insa.v_remitos where falta_legal or falta_cot;
  if n = 0 then raise exception 'La demo debería mostrar al menos un remito sin documentación'; end if;

  -- 5. Un parte cerrado no se puede modificar
  begin
    update insa.partes set kg_montados = kg_montados + 1 where id = (select min(id) from insa.partes where estado = 'cerrado');
    raise exception 'Se pudo modificar un parte cerrado';
  exception when raise_exception then
    if sqlerrm like 'Se pudo%' then raise; end if;
  end;

  -- 6. Códigos de pieza OBRA-MARCA-NN
  select count(*) into n from insa.piezas where codigo !~ '^[A-Z0-9]+-[A-Z0-9]+-[0-9]{2,}$';
  if n > 0 then raise exception '% piezas con código fuera de formato', n; end if;

  -- 7. CUIT de la empresa válido
  if not insa.cuit_valido('30-71722365-5') or insa.cuit_valido('30-71722365-4') then
    raise exception 'Validación de CUIT incorrecta';
  end if;

  -- 8. La pre-liquidación cuadra con las horas de los partes
  select abs((select sum(horas_normales + horas_extra) from insa.v_preliquidacion)
             - (select sum(horas_normales + horas_extra) from insa.parte_lineas)) into v;
  if v > 0 then raise exception 'Pre-liquidación no cuadra con los partes: %', v; end if;

  raise notice 'Verificaciones OK';
end $$;
do $$
declare v numeric;
begin
  -- 9. Los vales imputan acero y fabricación: costo de vales en v_costos_reales = materiales + horas
  select abs(coalesce((select sum(monto_ars) from insa.v_costos_reales where origen = 'Vale de producción'), 0)
           - coalesce((select sum(cantidad * costo_unitario) from insa.vale_materiales), 0)
           - coalesce((select sum(horas_taller * costo_hora_taller) from insa.vales_produccion), 0)) into v;
  if v > 1 then raise exception 'Costo de vales mal imputado: diferencia %', v; end if;
  raise notice 'Verificación de vales OK';
end $$;
