import { useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, et, fecha, n0, n2, usd } from '../lib/format'
import { Cargando } from '../components/ui'
import { Hoja } from '../components/Hoja'

const NO_FISCAL = 'Documento interno · no válido como comprobante fiscal'
const obraTxt = (o: any) => (o ? `${o.codigo} · ${o.nombre}` : '—')

/** Parte diario de obra */
export function ParteImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => ok(await sb.from('partes').select('*, obras(codigo,nombre), parte_lineas(*, empleados(nombre,legajo,convenio,categoria)), parte_perdidas(*), carga:cargado_por(nombre), cierre:cerrado_por(nombre)').eq('id', id).single()) as any, [id])
  if (!data) return <Cargando error={error} />
  const p = data
  const hh = p.parte_lineas.reduce((s: number, l: any) => s + Number(l.horas_normales) + Number(l.horas_extra), 0)
  return (
    <Hoja doc={{ tipo: 'parte', id: p.id }} titulo="PARTE DIARIO DE OBRA" numero={p.id} fechaDoc={p.fecha} leyenda={p.estado === 'cerrado' ? 'Cerrado' : 'Abierto: pendiente de cierre'}
      datos={[['Obra', obraTxt(p.obras)], ['Clima', p.clima], ['Tareas del día', p.tareas], ['Kg montados', n0(p.kg_montados)], ['Novedades', p.novedades]]}
      firmas={[{ rol: 'Líder de cuadrilla / supervisor que informa' }, { rol: 'Cargó', nombre: p.carga?.nombre }, { rol: 'Aprobó (cierre)', nombre: p.cierre?.nombre }]}>
      <table>
        <thead><tr><th>Legajo</th><th>Empleado</th><th>Convenio</th><th>Categoría</th><th className="num">Hs normales</th><th className="num">Hs extra</th><th>Tarea</th></tr></thead>
        <tbody>
          {p.parte_lineas.map((l: any) => <tr key={l.id}><td>{l.empleados.legajo}</td><td>{l.empleados.nombre}</td><td>{l.empleados.convenio}</td><td>{l.empleados.categoria}</td><td className="num">{n2(l.horas_normales)}</td><td className="num">{n2(l.horas_extra)}</td><td>{l.tarea ?? ''}</td></tr>)}
          <tr className="total"><td colSpan={4}>{p.parte_lineas.length} presentes</td><td className="num" colSpan={2}>{n2(hh)} HH</td><td></td></tr>
        </tbody>
      </table>
      {p.parte_perdidas.length > 0 && (
        <>
          <h3>Horas perdidas</h3>
          <table>
            <thead><tr><th>Causa</th><th>Responsable</th><th className="num">HH</th><th>Detalle</th></tr></thead>
            <tbody>{p.parte_perdidas.map((x: any) => <tr key={x.id}><td>{et(x.causa)}</td><td>{et(x.responsable)}</td><td className="num">{n2(x.horas_hombre)}</td><td>{x.descripcion ?? ''}</td></tr>)}</tbody>
          </table>
        </>
      )}
    </Hoja>
  )
}

/** Entrega de fondos, devolución o rendición de gasto de caja chica */
export function CajaImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => ok(await sb.from('caja_movimientos').select('*, obras(codigo,nombre), cajas(fondo_fijo, empleados(nombre,legajo)), carga:cargado_por(nombre), revisa:revisado_por(nombre)').eq('id', id).single()) as any, [id])
  if (!data) return <Cargando error={error} />
  const m = data
  const persona = m.cajas.empleados
  const titulo = m.tipo === 'entrega' ? 'RECIBO DE ENTREGA DE FONDOS' : m.tipo === 'devolucion' ? 'RECIBO DE DEVOLUCIÓN DE FONDOS' : 'RENDICIÓN DE GASTO'
  const firmas = m.tipo === 'entrega'
    ? [{ rol: 'Entregó (Administración)', nombre: m.carga?.nombre }, { rol: 'Recibí conforme', nombre: persona.nombre }]
    : m.tipo === 'devolucion'
      ? [{ rol: 'Devolvió', nombre: persona.nombre }, { rol: 'Recibió (Administración)', nombre: m.carga?.nombre }]
      : [{ rol: 'Rindió', nombre: persona.nombre }, { rol: 'Cargó', nombre: m.carga?.nombre }, { rol: m.estado === 'rechazado' ? 'Rechazó' : 'Aprobó', nombre: m.revisa?.nombre }]
  return (
    <Hoja doc={{ tipo: 'caja', id: m.id }} titulo={titulo} numero={m.id} fechaDoc={m.fecha} leyenda={NO_FISCAL}
      datos={[
        [m.tipo === 'entrega' ? 'Entregado a' : m.tipo === 'devolucion' ? 'Devuelve' : 'Rinde', `${persona.nombre} (legajo ${persona.legajo})`],
        ['Obra', m.obras ? obraTxt(m.obras) : 'Sin obra asignada'],
        ['Rubro', m.rubro], ['Detalle', m.descripcion], ['Comprobante', m.comprobante],
        ['Estado', m.tipo === 'gasto' ? et(m.estado) + (m.motivo_rechazo ? ` · ${m.motivo_rechazo}` : '') : null],
      ]}
      firmas={firmas}>
      <div className="monto-grande">Importe: {ars(m.monto)}</div>
      {m.tipo === 'gasto' && <p className="small">Se adjunta el comprobante original del gasto.</p>}
    </Hoja>
  )
}

/** Vale de producción: material retirado del depósito de planta, horas y piezas terminadas */
export function ValeImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const [v, mats, pzs] = await Promise.all([
      sb.from('v_vales').select('*').eq('id', id).single().then(ok),
      sb.from('vale_materiales').select('*, materiales(codigo)').eq('vale_id', id).order('id').then(ok),
      sb.from('piezas').select('codigo,descripcion,kg_teoricos,kg_reales').eq('vale_id', id).order('codigo').then(ok),
    ])
    const carga = ok(await sb.from('perfiles').select('nombre').eq('id', (v as any).cargado_por).maybeSingle()) as any
    return { v: v as any, mats: mats as any[], pzs: pzs as any[], carga }
  }, [id])
  if (!data) return <Cargando error={error} />
  const { v, mats, pzs } = data
  return (
    <Hoja doc={{ tipo: 'vale', id: v.id }} titulo="VALE DE PRODUCCIÓN" numero={v.numero} fechaDoc={v.fecha} leyenda={v.anulado ? 'ANULADO' : NO_FISCAL}
      datos={[['Obra', v.obra_codigo], ['Orden de trabajo', `${v.orden_numero} · ${v.orden_descripcion}`], ['Responsable', v.responsable], ['Horas de taller', n2(v.horas_taller)], ['Observaciones', v.observaciones]]}
      firmas={[{ rol: 'Entregó (depósito de planta)', nombre: data.carga?.nombre }, { rol: 'Retiró (taller)', nombre: v.responsable }, { rol: 'Autorizó' }]}>
      <h3>Material retirado</h3>
      <table>
        <thead><tr><th>Código</th><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Kg</th></tr></thead>
        <tbody>
          {mats.length === 0 && <tr><td colSpan={5} className="muted">Sin material</td></tr>}
          {mats.map((m) => <tr key={m.id}><td>{m.materiales?.codigo ?? '—'}</td><td>{m.descripcion}</td><td className="num">{n2(m.cantidad)}</td><td>{m.unidad}</td><td className="num">{n0(m.kg)}</td></tr>)}
        </tbody>
      </table>
      {pzs.length > 0 && (
        <>
          <h3>Piezas terminadas</h3>
          <table>
            <thead><tr><th>Código</th><th>Descripción</th><th className="num">Kg teóricos</th><th className="num">Kg reales</th></tr></thead>
            <tbody>{pzs.map((p) => <tr key={p.codigo}><td>{p.codigo}</td><td>{p.descripcion}</td><td className="num">{n0(p.kg_teoricos)}</td><td className="num">{n0(p.kg_reales)}</td></tr>)}</tbody>
          </table>
        </>
      )}
    </Hoja>
  )
}

/** Guía de transporte (hoja de ruta interna) */
export function GuiaImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const [g, rems] = await Promise.all([
      sb.from('v_guias').select('*').eq('id', id).single().then(ok),
      sb.from('guia_remitos').select('remitos(id, numero, nro_remito_legal, nro_cot, destinatario, remito_items(kg))').eq('guia_id', id).then(ok),
    ])
    return { g: g as any, rems: (rems as any[]).map((x) => x.remitos) }
  }, [id])
  if (!data) return <Cargando error={error} />
  const { g, rems } = data
  return (
    <Hoja doc={{ tipo: 'guia', id: g.id }} titulo="GUÍA DE TRANSPORTE" numero={g.numero} fechaDoc={g.fecha} leyenda="Hoja de ruta interna · no reemplaza remito legal ni COT"
      datos={[['Obra destino', `${g.obra_codigo} · ${g.obra_nombre}`], ['Origen', g.origen], ['Vehículo', g.flete_contratado ? 'Flete contratado' : `${g.patente} · ${g.vehiculo}`], ['Chofer / transportista', g.flete_contratado ? g.transportista : g.chofer], ['Km ida y vuelta', n0(g.km_ida_vuelta)], ['Carga', `${n0(g.kg_carga)} kg`], ['Observaciones', g.observaciones]]}
      firmas={[{ rol: 'Despachó (planta)' }, { rol: 'Chofer / transportista', nombre: g.flete_contratado ? g.transportista : g.chofer }, { rol: 'Recibió en obra', nota: 'Indicar faltantes o daños' }]}>
      <h3>Remitos que viajan</h3>
      <table>
        <thead><tr><th>Remito interno</th><th>Remito legal</th><th>COT</th><th>Entregar a</th><th className="num">Kg</th></tr></thead>
        <tbody>{rems.map((r: any) => <tr key={r.id}><td>{String(r.numero).padStart(6, '0')}</td><td>{r.nro_remito_legal ?? '________'}</td><td>{r.nro_cot ?? '________'}</td><td>{r.destinatario ?? ''}</td><td className="num">{n0(r.remito_items.reduce((s: number, i: any) => s + Number(i.kg), 0))}</td></tr>)}</tbody>
      </table>
    </Hoja>
  )
}

/** Constancia de recepción de mercadería contra orden de compra */
export function RecepcionImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const r: any = ok(await sb.from('recepciones').select('*, depositos(nombre), recibe:recibido_por(nombre), recepcion_items(cantidad, oc_items(descripcion, unidad, cantidad, precio_unitario, material_id, materiales(codigo)))').eq('id', id).single())
    const oc: any = ok(await sb.from('v_ordenes_compra').select('*').eq('id', r.oc_id).single())
    return { r, oc }
  }, [id])
  if (!data) return <Cargando error={error} />
  const { r, oc } = data
  const plata = (v: number) => (oc.moneda === 'USD' ? usd(v) : ars(v))
  return (
    <Hoja doc={{ tipo: 'recepcion', id: r.id }} titulo="CONSTANCIA DE RECEPCIÓN" numero={r.id} fechaDoc={r.fecha} leyenda={NO_FISCAL}
      datos={[['Proveedor', oc.proveedor], ['Orden de compra', `N° ${String(oc.numero).padStart(5, '0')} del ${fecha(oc.fecha)}`], ['Remito del proveedor', r.remito_proveedor], ['Ingresó a', r.depositos?.nombre ?? (oc.obra ? `Costo de obra ${oc.obra_codigo}` : '—')], ['Obra', oc.obra ? `${oc.obra_codigo} · ${oc.obra}` : 'Stock general'], ['Observaciones', r.observaciones]]}
      firmas={[{ rol: 'Recibió', nombre: r.recibe?.nombre }, { rol: 'Controló cantidades y estado' }]}>
      <table>
        <thead><tr><th>Código</th><th>Descripción</th><th className="num">Recibido</th><th>Unidad</th><th className="num">Pedido en OC</th><th className="num">Precio unit.</th></tr></thead>
        <tbody>{r.recepcion_items.map((i: any, k: number) => <tr key={k}><td>{i.oc_items.materiales?.codigo ?? '—'}</td><td>{i.oc_items.descripcion}</td><td className="num">{n2(i.cantidad)}</td><td>{i.oc_items.unidad}</td><td className="num">{n2(i.oc_items.cantidad)}</td><td className="num">{plata(i.oc_items.precio_unitario)}</td></tr>)}</tbody>
      </table>
    </Hoja>
  )
}

const TIT_STOCK: Record<string, string> = { ingreso: 'INGRESO A DEPÓSITO', transferencia: 'VALE DE TRANSFERENCIA', consumo: 'VALE DE CONSUMO', ajuste: 'AJUSTE DE STOCK' }

/** Movimiento manual de stock: ingreso, transferencia entre depósitos, consumo o ajuste */
export function StockImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => ok(await sb.from('stock_movimientos').select('*, materiales(codigo,descripcion,unidad,calidad), origen:origen_id(nombre), destino:destino_id(nombre), obras(codigo,nombre), carga:cargado_por(nombre)').eq('id', id).single()) as any, [id])
  if (!data) return <Cargando error={error} />
  const m = data
  return (
    <Hoja doc={{ tipo: 'stock', id: m.id }} titulo={TIT_STOCK[m.tipo]} numero={m.id} fechaDoc={m.fecha} leyenda={NO_FISCAL}
      datos={[['Desde', m.origen?.nombre], ['Hacia', m.destino?.nombre ?? (m.tipo === 'consumo' ? 'Consumido' : null)], ['Imputado a obra', m.obras ? obraTxt(m.obras) : null], ['Referencia', m.referencia]]}
      firmas={m.tipo === 'ingreso' ? [{ rol: 'Recibió en depósito', nombre: m.carga?.nombre }, { rol: 'Controló' }] : [{ rol: 'Entregó', nombre: m.carga?.nombre }, { rol: 'Recibió' }, { rol: 'Autorizó' }]}>
      <table>
        <thead><tr><th>Código</th><th>Material</th><th>Calidad</th><th className="num">Cantidad</th><th>Unidad</th>{m.tipo === 'ingreso' && <th className="num">Costo unit.</th>}</tr></thead>
        <tbody><tr><td>{m.materiales.codigo}</td><td>{m.materiales.descripcion}</td><td>{m.materiales.calidad ?? ''}</td><td className="num">{n2(m.cantidad)}</td><td>{m.materiales.unidad}</td>{m.tipo === 'ingreso' && <td className="num">{ars(m.costo_unitario)}</td>}</tr></tbody>
      </table>
    </Hoja>
  )
}
