import { useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import StockNav from '../components/StockNav'
import { ars, fecha, hoy, n0 } from '../lib/format'
import { Aviso, Cargando, Seccion } from '../components/ui'

/** Misma fórmula que insa.costo_km_vehiculo: fijo mensual / km mensuales + consumo × precio / 100 */
export const costoKm = (v: any) => (v ? Number(v.costo_fijo_mensual) / Number(v.km_mensuales) + (Number(v.consumo_l_100km) * Number(v.precio_combustible)) / 100 : 0)

export default function Guias() {
  const [nueva, setNueva] = useState(false)
  const nav = useNavigate()
  const { data, error } = useCarga(async () => {
    const [guias, obras, vehiculos] = await Promise.all([
      sb.from('v_guias').select('*').order('numero', { ascending: false }).then(ok),
      sb.from('obras').select('id,codigo,nombre,km_desde_planta').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
      sb.from('vehiculos').select('*').eq('activo', true).then(ok),
    ])
    return { guias: guias as any[], obras: obras as any[], vehiculos: vehiculos as any[] }
  })
  if (!data) return <Cargando error={error} />

  // Costo de flete por tonelada y por obra (TB-02)
  const porObra: Record<string, { costo: number; kg: number; viajes: number }> = {}
  data.guias.forEach((g) => {
    const x = (porObra[g.obra_codigo] ??= { costo: 0, kg: 0, viajes: 0 })
    x.costo += Number(g.costo_viaje); x.kg += Number(g.kg_carga); x.viajes++
  })

  return (
    <>
      <h1>Stock</h1>
      <StockNav />
      <div className="kpis">
        {Object.entries(porObra).map(([cod, x]) => (
          <div className="kpi" key={cod}>
            <div className="kpi-label">Flete {cod}</div>
            <div className="kpi-valor">{ars(x.kg ? (x.costo / x.kg) * 1000 : null)} / t</div>
            <div className="kpi-sub">{x.viajes} viajes · {n0(x.kg / 1000)} t · {ars(x.costo)}</div>
          </div>
        ))}
      </div>
      <Seccion titulo="Viajes" acciones={<button onClick={() => setNueva(!nueva)}>{nueva ? 'Cancelar' : 'Nueva guía'}</button>}>
        {nueva && <NuevaGuia obras={data.obras} vehiculos={data.vehiculos} onListo={async (numero) => { setNueva(false); const g: any = ok(await sb.from('guias').select('id').eq('numero', numero).single()); nav(`/guias/${g.id}/imprimir`) }} />}
        <table>
          <thead><tr><th>N°</th><th>Fecha</th><th>Obra</th><th>Vehículo</th><th>Chofer / transportista</th><th className="num">Km i/v</th><th className="num">Kg</th><th className="num">Costo viaje</th><th className="num">$/t</th><th>Documentación</th><th></th></tr></thead>
          <tbody>
            {data.guias.map((g) => (
              <tr key={g.id}>
                <td>{g.numero}</td>
                <td>{fecha(g.fecha)}</td>
                <td>{g.obra_codigo}</td>
                <td>{g.flete_contratado ? 'Flete contratado' : `${g.patente} · ${g.vehiculo}`}</td>
                <td>{g.flete_contratado ? g.transportista : g.chofer}</td>
                <td className="num">{n0(g.km_ida_vuelta)}</td>
                <td className="num">{n0(g.kg_carga)}</td>
                <td className="num">{ars(g.costo_viaje)}{!g.flete_contratado && <div className="muted small">{ars(g.costo_km)}/km</div>}</td>
                <td className="num">{Number(g.kg_carga) ? ars((g.costo_viaje / g.kg_carga) * 1000) : '—'}</td>
                <td>{g.falta_documentacion ? <span className="badge b-rojo">Falta remito legal o COT</span> : <span className="verde">Completa</span>}</td>
                <td><Link to={`/guias/${g.id}/imprimir`}>PDF</Link></td>
              </tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">Vehículo propio: km × costo estándar por km + días de chofer + peajes. El costo por km sale de los parámetros del vehículo (Configuración), que Administración actualiza cada mes. Flete contratado: importe de la factura. El costo se imputa a la obra de destino.</p>
      </Seccion>
    </>
  )
}

function NuevaGuia({ obras, vehiculos, onListo }: { obras: any[]; vehiculos: any[]; onListo: (numero: number) => void }) {
  const [g, setG] = useState<any>({ fecha: hoy(), flete_contratado: false, dias_chofer: 1, costo_chofer_dia: 95000, peajes: 0, km_ida_vuelta: 0 })
  const [remitos, setRemitos] = useState<any[]>([])
  const [sel, setSel] = useState<number[]>([])
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setG({ ...g, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value || null })

  const elegirObra = async (id: number) => {
    const o = obras.find((x) => x.id === id)
    setG({ ...g, obra_id: id, km_ida_vuelta: o?.km_desde_planta ? Number(o.km_desde_planta) * 2 : 0 })
    const rs = ok(await sb.from('v_remitos').select('*').eq('obra_id', id).is('guia_numero', null).neq('estado', 'anulado')) as any[]
    setRemitos(rs)
    setSel(rs.map((r) => r.id))
  }
  const v = vehiculos.find((x) => x.id === Number(g.vehiculo_id))
  const kg = remitos.filter((r) => sel.includes(r.id)).reduce((s, r) => s + Number(r.kg_total), 0)
  const costo = g.flete_contratado ? Number(g.costo_flete_factura || 0) : Number(g.km_ida_vuelta) * costoKm(v) + Number(g.dias_chofer) * Number(g.costo_chofer_dia) + Number(g.peajes)
  const faltaDoc = remitos.filter((r) => sel.includes(r.id) && (!r.nro_remito_legal || (r.requiere_cot && !r.nro_cot)))

  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      if (!sel.length) return setErr('Elegí al menos un remito que viaja: la guía documenta la carga.')
      const numero = ok(await sb.rpc('registrar_guia', { p: { ...g, remitos: sel } })) as number
      onListo(numero)
    } catch (e) { setErr((e as Error).message) }
  }
  return (
    <form onSubmit={guardar} className="caja-form">
      <div className="form-grid">
        <label>Obra destino<select required onChange={(e) => elegirObra(Number(e.target.value))}><option value="">Elegir…</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select></label>
        <label>Fecha<input type="date" value={g.fecha} onChange={set('fecha')} /></label>
        <label className="check"><input type="checkbox" checked={g.flete_contratado} onChange={set('flete_contratado')} /> Flete contratado</label>
        {g.flete_contratado ? (
          <>
            <label>Transportista<input required onChange={set('transportista')} /></label>
            <label>Importe de la factura<input type="number" required onChange={set('costo_flete_factura')} /></label>
          </>
        ) : (
          <>
            <label>Vehículo<select required onChange={set('vehiculo_id')}><option value="">Elegir…</option>{vehiculos.map((x) => <option key={x.id} value={x.id}>{x.patente} · {x.descripcion}</option>)}</select></label>
            <label>Chofer<input onChange={set('chofer')} /></label>
            <label>Días de chofer<input type="number" step="0.5" value={g.dias_chofer} onChange={set('dias_chofer')} /></label>
            <label>Costo chofer por día<input type="number" value={g.costo_chofer_dia} onChange={set('costo_chofer_dia')} /></label>
            <label>Peajes<input type="number" value={g.peajes} onChange={set('peajes')} /></label>
          </>
        )}
        <label>Km ida y vuelta<input type="number" value={g.km_ida_vuelta} onChange={set('km_ida_vuelta')} /></label>
      </div>
      {g.obra_id && (
        <>
          <h3>Remitos que viajan</h3>
          {remitos.length === 0 ? <p className="muted">No hay remitos de esta obra sin guía. Emití el remito primero.</p> : remitos.map((r) => (
            <label key={r.id} className="check">
              <input type="checkbox" checked={sel.includes(r.id)} onChange={(e) => setSel(e.target.checked ? [...sel, r.id] : sel.filter((x) => x !== r.id))} />
              Remito {String(r.numero).padStart(6, '0')} · {n0(r.kg_total)} kg
            </label>
          ))}
          <p><strong>Costo del viaje: {ars(costo)}</strong> {kg > 0 && <span className="muted">· {n0(kg)} kg · {ars((costo / kg) * 1000)}/t</span>} {v && <span className="muted">· {ars(costoKm(v))}/km · capacidad {n0(v.capacidad_kg)} kg</span>}</p>
          {v && kg > Number(v.capacidad_kg) && <Aviso tipo="error">La carga supera la capacidad del vehículo.</Aviso>}
          {faltaDoc.length > 0 && <Aviso tipo="alerta">{faltaDoc.length} remito(s) salen sin número de remito legal o COT. Se puede guardar, pero queda la alerta hasta cargarlos.</Aviso>}
        </>
      )}
      {err && <div className="error">{err}</div>}
      <button type="submit" disabled={!g.obra_id}>Guardar guía</button>
    </form>
  )
}
