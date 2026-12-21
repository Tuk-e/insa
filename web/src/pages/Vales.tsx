import { useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, et, fecha, hoy, n0, n2 } from '../lib/format'
import { Aviso, Cargando, Seccion } from '../components/ui'

type Linea = { material_id: string; descripcion: string; cantidad: string; unidad: string; kg: string; costo_unitario: string; es_acero: boolean }
const LINEA: Linea = { material_id: '', descripcion: '', cantidad: '', unidad: 'u', kg: '', costo_unitario: '', es_acero: true }

export default function Vales() {
  const [nuevo, setNuevo] = useState(false)
  const nav = useNavigate()
  const { data, error } = useCarga(async () => ok(await sb.from('v_vales').select('*').order('numero', { ascending: false })) as any[])
  if (!data) return <Cargando error={error} />
  return (
    <>
      <h1>Vales de producción</h1>
      <p className="muted">El vale registra lo que se hizo en planta contra una orden: el material que salió (descuenta el stock de planta), las horas de taller y las piezas que quedaron terminadas. Imputa acero y fabricación a la obra.</p>
      <Seccion titulo="Vales" acciones={<button onClick={() => setNuevo(!nuevo)}>{nuevo ? 'Cancelar' : 'Nuevo vale'}</button>}>
        {nuevo && <NuevoVale onListo={async (numero) => { setNuevo(false); const v: any = ok(await sb.from('vales_produccion').select('id').eq('numero', numero).single()); nav(`/vales/${v.id}/imprimir`) }} />}
        <table>
          <thead><tr><th>N°</th><th>Fecha</th><th>Obra</th><th>Orden</th><th>Responsable</th><th className="num">Kg acero</th><th className="num">Horas</th><th className="num">Piezas</th><th className="num">Acero</th><th className="num">Mano de obra + consumibles</th><th></th></tr></thead>
          <tbody>
            {data.map((v) => (
              <tr key={v.id} className={v.anulado ? 'ausente' : ''}>
                <td>{String(v.numero).padStart(5, '0')}</td><td>{fecha(v.fecha)}</td><td>{v.obra_codigo}</td>
                <td>{v.orden_numero}<div className="muted small">{v.orden_descripcion}</div></td>
                <td>{v.responsable ?? '—'}</td><td className="num">{n0(v.kg_acero)}</td><td className="num">{n0(v.horas_taller)}</td>
                <td className="num">{v.piezas} <span className="muted small">({n0(v.kg_piezas)} kg)</span></td>
                <td className="num">{ars(v.costo_acero)}</td><td className="num">{ars(Number(v.costo_mano_obra) + Number(v.costo_consumibles))}</td>
                <td><Link to={`/vales/${v.id}/imprimir`}>PDF</Link></td>
              </tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">Rendimiento de material = kg de piezas terminadas / kg de acero consumido. La diferencia son recortes (reingresarlos al stock como remanente) y scrap.</p>
      </Seccion>
    </>
  )
}

function NuevoVale({ onListo }: { onListo: (numero: number) => void }) {
  const { data } = useCarga(async () => {
    const [ords, mats, stock, param] = await Promise.all([
      sb.from('ordenes').select('id,numero,descripcion,obra_id,estado,obras(codigo)').in('estado', ['aprobado', 'programado', 'en_fabricacion', 'en_control']).order('numero').then(ok),
      sb.from('materiales').select('*').eq('activo', true).order('codigo').then(ok),
      sb.from('v_stock').select('*').eq('tipo_deposito', 'planta').then(ok),
      sb.from('parametros').select('valor').eq('clave', 'costo_hora_taller').maybeSingle().then(ok),
    ])
    return { ords: ords as any[], mats: mats as any[], stock: stock as any[], costoHora: (param as any)?.valor ?? 0 }
  })
  const [v, setV] = useState<any>({ fecha: hoy(), horas_taller: '' })
  const [lineas, setLineas] = useState<Linea[]>([{ ...LINEA }])
  const [piezas, setPiezas] = useState<any[]>([])
  const [sel, setSel] = useState<Record<number, string>>({})
  const [err, setErr] = useState<string | null>(null)
  if (!data) return <Cargando />

  const elegirOrden = async (id: string) => {
    const o = data.ords.find((x) => String(x.id) === id)
    setV({ ...v, orden_id: id })
    setSel({})
    if (!o) return setPiezas([])
    setPiezas(ok(await sb.from('piezas').select('*').eq('obra_id', o.obra_id).in('estado', ['en_bom', 'en_fabricacion']).order('marca').order('nro')) as any[])
  }
  const setL = (i: number, k: keyof Linea, val: any) => setLineas(lineas.map((l, j) => {
    if (j !== i) return l
    const n = { ...l, [k]: val }
    if (k === 'material_id') {
      const m = data.mats.find((x) => String(x.id) === val)
      const st = data.stock.find((x) => String(x.material_id) === val)
      if (m) Object.assign(n, { descripcion: m.descripcion, unidad: m.unidad, es_acero: ['chapa', 'perfil'].includes(m.familia), costo_unitario: st?.costo_promedio ?? '' })
    }
    if ((k === 'cantidad' || k === 'material_id') && n.material_id) {
      const m = data.mats.find((x) => String(x.id) === n.material_id)
      if (m?.kg_por_unidad && n.cantidad) n.kg = String(Math.round(Number(n.cantidad) * Number(m.kg_por_unidad)))
    }
    return n
  }))
  const disponible = (matId: string) => data.stock.find((x) => String(x.material_id) === matId)?.cantidad

  const costoHora = v.costo_hora_taller ?? data.costoHora
  const lin = lineas.filter((l) => l.descripcion && Number(l.cantidad) > 0)
  const kgAcero = lin.filter((l) => l.es_acero).reduce((s, l) => s + Number(l.kg || 0), 0)
  const kgPiezas = Object.entries(sel).reduce((s, [id, kg]) => s + Number(kg || piezas.find((p) => p.id === Number(id))?.kg_teoricos || 0), 0)
  const total = lin.reduce((s, l) => s + Number(l.cantidad) * Number(l.costo_unitario || 0), 0) + Number(v.horas_taller || 0) * Number(costoHora)

  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    setErr(null)
    try {
      // La base valida la orden, el stock y las piezas, y graba todo junto
      const numero = ok(await sb.rpc('registrar_vale', { p: {
        fecha: v.fecha, orden_id: Number(v.orden_id), responsable: v.responsable || null, horas_taller: Number(v.horas_taller || 0), costo_hora_taller: Number(costoHora), observaciones: v.observaciones || null,
        materiales: lin.map((l) => ({ material_id: l.material_id ? Number(l.material_id) : null, descripcion: l.descripcion, cantidad: Number(l.cantidad), unidad: l.unidad, kg: Number(l.kg || 0), costo_unitario: Number(l.costo_unitario || 0), es_acero: l.es_acero })),
        piezas: Object.entries(sel).map(([id, kg]) => ({ id: Number(id), kg_reales: kg ? Number(kg) : null })),
      } })) as number
      onListo(numero as number)
    } catch (er) {
      setErr((er as Error).message)
    }
  }

  return (
    <form className="caja-form" onSubmit={guardar}>
      <div className="form-grid">
        <label className="span2">Orden<select required onChange={(e) => elegirOrden(e.target.value)}><option value="">Elegir…</option>{data.ords.map((o) => <option key={o.id} value={o.id}>{o.obras.codigo} · {o.numero} · {o.descripcion} ({et(o.estado)})</option>)}</select></label>
        <label>Fecha<input type="date" value={v.fecha} onChange={(e) => setV({ ...v, fecha: e.target.value })} /></label>
        <label>Responsable<input onChange={(e) => setV({ ...v, responsable: e.target.value })} placeholder="Soldador, jefe de taller…" /></label>
        <label>Horas de taller<input type="number" step="0.5" min={0} value={v.horas_taller} onChange={(e) => setV({ ...v, horas_taller: e.target.value })} /></label>
        <label>Costo hora ($)<input type="number" value={costoHora} onChange={(e) => setV({ ...v, costo_hora_taller: e.target.value })} /></label>
        <label className="span2">Observaciones<input onChange={(e) => setV({ ...v, observaciones: e.target.value })} /></label>
      </div>

      <h3>Material consumido</h3>
      <table>
        <thead><tr><th>Material del stock de planta</th><th>Descripción</th><th>Cantidad</th><th>Unidad</th><th>Kg</th><th>Costo unitario</th><th>Acero</th><th></th></tr></thead>
        <tbody>
          {lineas.map((l, i) => (
            <tr key={i}>
              <td><select value={l.material_id} onChange={(e) => setL(i, 'material_id', e.target.value)}><option value="">— otro (sin stock) —</option>{data.mats.map((m) => <option key={m.id} value={m.id}>{m.codigo} {disponible(String(m.id)) !== undefined ? `(hay ${n2(disponible(String(m.id)))})` : '(sin stock)'}</option>)}</select></td>
              <td><input value={l.descripcion} onChange={(e) => setL(i, 'descripcion', e.target.value)} /></td>
              <td><input className="corto" type="number" step="0.001" value={l.cantidad} onChange={(e) => setL(i, 'cantidad', e.target.value)} /></td>
              <td><input className="corto" value={l.unidad} onChange={(e) => setL(i, 'unidad', e.target.value)} /></td>
              <td><input className="corto" type="number" value={l.kg} onChange={(e) => setL(i, 'kg', e.target.value)} /></td>
              <td><input className="medio" type="number" step="0.01" value={l.costo_unitario} disabled={!!l.material_id} title={l.material_id ? 'Material de stock: se valúa al costo promedio' : ''} onChange={(e) => setL(i, 'costo_unitario', e.target.value)} /></td>
              <td><input type="checkbox" checked={l.es_acero} onChange={(e) => setL(i, 'es_acero', e.target.checked)} /></td>
              <td><button type="button" className="link" onClick={() => setLineas(lineas.filter((_, j) => j !== i))}>Quitar</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      <div><button type="button" className="sec" onClick={() => setLineas([...lineas, { ...LINEA }])}>Agregar material</button></div>

      {v.orden_id && (
        <>
          <h3>Piezas terminadas en este vale</h3>
          {piezas.length === 0 ? <p className="muted">No hay piezas pendientes de fabricar en esta obra.</p> : (
            <table>
              <thead><tr><th></th><th>Código</th><th>Descripción</th><th className="num">Kg teóricos</th><th>Kg reales (balanza)</th></tr></thead>
              <tbody>
                {piezas.map((p) => (
                  <tr key={p.id}>
                    <td><input type="checkbox" checked={p.id in sel} onChange={(e) => { const s = { ...sel }; if (e.target.checked) s[p.id] = ''; else delete s[p.id]; setSel(s) }} /></td>
                    <td>{p.codigo}</td><td>{p.descripcion}</td><td className="num">{n0(p.kg_teoricos)}</td>
                    <td>{p.id in sel && <input className="corto" type="number" placeholder={String(p.kg_teoricos ?? '')} value={sel[p.id]} onChange={(e) => setSel({ ...sel, [p.id]: e.target.value })} />}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </>
      )}
      <p><strong>Costo del vale: {ars(total)}</strong> · {n0(kgAcero)} kg de acero{kgPiezas > 0 && kgAcero > 0 && <> · rendimiento {n0((100 * kgPiezas) / kgAcero)} % ({n0(kgPiezas)} kg en piezas)</>}</p>
      {kgPiezas > kgAcero && kgAcero > 0 && <Aviso tipo="alerta">Las piezas pesan más que el acero consumido: falta cargar material o hay piezas de vales anteriores.</Aviso>}
      {err && <div className="error">{err}</div>}
      <div><button type="submit" disabled={!v.orden_id}>Guardar vale</button></div>
    </form>
  )
}
