import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, fecha, n0 } from '../lib/format'
import { Cargando, Seccion } from '../components/ui'
import { costoKm } from './Guias'

const TIPOS: Record<string, string> = { vehiculo: 'Vehículo', elevador: 'Elevador de personas', manipulador: 'Manipulador telescópico', grua: 'Grúa', generador: 'Generador', soldadora: 'Soldadora', otro: 'Otro' }
const SEMANAS = 12

/** Lunes de la semana de una fecha (fechas locales, sin UTC) */
function lunes(d: Date) {
  const x = new Date(d.getFullYear(), d.getMonth(), d.getDate())
  x.setDate(x.getDate() - ((x.getDay() + 6) % 7))
  return x
}
const iso = (d: Date) => d.toLocaleDateString('en-CA')
const ddmm = (d: Date) => d.toLocaleDateString('es-AR', { day: '2-digit', month: '2-digit' })

export default function Equipos() {
  const [desde, setDesde] = useState(() => lunes(new Date()))
  const [form, setForm] = useState<'vehiculo' | 'equipo' | 'reserva' | null>(null)
  const [edit, setEdit] = useState<any>(null)
  const { data, error, recargar } = useCarga(async () => {
    const [veh, eqs, res, obras] = await Promise.all([
      sb.from('vehiculos').select('*, obras:ubicacion_obra_id(codigo)').order('patente').then(ok),
      sb.from('equipos').select('*, obras:ubicacion_obra_id(codigo)').eq('activo', true).order('tipo').order('codigo').then(ok),
      sb.from('reservas').select('*, obras(codigo)').then(ok),
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
    ])
    return { veh: veh as any[], eqs: eqs as any[], res: res as any[], obras: obras as any[] }
  })
  if (!data) return <Cargando error={error} />

  const semanas = Array.from({ length: SEMANAS }, (_, i) => { const d = new Date(desde); d.setDate(d.getDate() + i * 7); return d })
  const recursos = [
    ...data.eqs.map((e) => ({ key: `e${e.id}`, nombre: `${e.codigo} · ${e.descripcion}`, tipo: TIPOS[e.tipo], filtro: (r: any) => r.equipo_id === e.id })),
    ...data.veh.map((v) => ({ key: `v${v.id}`, nombre: `${v.patente} · ${v.descripcion}`, tipo: 'Vehículo', filtro: (r: any) => r.vehiculo_id === v.id })),
  ]
  const celda = (filtro: (r: any) => boolean, sem: Date) => {
    const fin = new Date(sem); fin.setDate(fin.getDate() + 6)
    return data.res.filter(filtro).find((r) => r.desde <= iso(fin) && r.hasta >= iso(sem))
  }
  const ubic = (x: any) => x.obras?.codigo ? `Obra ${x.obras.codigo}` : x.ubicacion ?? '—'
  const mover = (d: number) => { const x = new Date(desde); x.setDate(x.getDate() + d * 7); setDesde(x) }

  return (
    <>
      <h1>Vehículos y equipos</h1>
      <Seccion
        titulo="Agenda de ocupación por semana"
        acciones={
          <>
            <button className="sec" onClick={() => mover(-4)}>‹ 4 semanas</button>
            <button className="sec" onClick={() => setDesde(lunes(new Date()))}>Hoy</button>
            <button className="sec" onClick={() => mover(4)}>4 semanas ›</button>
            <button onClick={() => setForm(form === 'reserva' ? null : 'reserva')}>Reservar</button>
          </>
        }
      >
        {form === 'reserva' && <FormReserva veh={data.veh} eqs={data.eqs} obras={data.obras} onListo={() => { setForm(null); recargar() }} />}
        <div className="scroll">
          <table className="agenda">
            <thead><tr><th>Recurso</th>{semanas.map((s) => <th key={iso(s)} className="sem">{ddmm(s)}</th>)}</tr></thead>
            <tbody>
              {recursos.map((r) => (
                <tr key={r.key}>
                  <td><div>{r.nombre}</div><div className="muted small">{r.tipo}</div></td>
                  {semanas.map((s) => {
                    const x = celda(r.filtro, s)
                    return <td key={iso(s)} className={x ? 'ocupada' : 'libre'} title={x ? `${x.obras?.codigo ?? ''} ${fecha(x.desde)} al ${fecha(x.hasta)} ${x.nota ?? ''}` : 'Libre'}>{x ? x.obras?.codigo ?? '•' : ''}</td>
                  })}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <p className="muted nota">Cada columna es una semana (desde el lunes). Las celdas marcadas muestran la obra que tiene reservado el recurso; pasá el mouse para ver fechas. El sistema no deja reservar un recurso dos veces en las mismas fechas.</p>
      </Seccion>

      <Seccion titulo="Equipos" acciones={<button onClick={() => { setEdit(null); setForm(form === 'equipo' ? null : 'equipo') }}>Nuevo equipo</button>}>
        {form === 'equipo' && <FormEquipo inicial={edit} obras={data.obras} onListo={() => { setForm(null); setEdit(null); recargar() }} />}
        <table>
          <thead><tr><th>Código</th><th>Equipo</th><th>Tipo</th><th>Propiedad</th><th className="num">Costo diario</th><th>Dónde está</th><th></th></tr></thead>
          <tbody>
            {data.eqs.map((e) => (
              <tr key={e.id}><td>{e.codigo}</td><td>{e.descripcion}</td><td>{TIPOS[e.tipo]}</td><td>{e.propio ? 'Propio' : `Alquilado · ${e.proveedor ?? ''}`}</td><td className="num">{ars(e.costo_diario)}</td><td>{ubic(e)}</td>
                <td><button className="link" onClick={() => { setEdit({ ...e, ubicacion_obra_id: e.ubicacion_obra_id ?? '' }); setForm('equipo') }}>Editar</button></td></tr>
            ))}
          </tbody>
        </table>
      </Seccion>

      <Seccion titulo="Vehículos propios" acciones={<button onClick={() => { setEdit(null); setForm(form === 'vehiculo' ? null : 'vehiculo') }}>Nuevo vehículo</button>}>
        {form === 'vehiculo' && <FormVehiculo inicial={edit} obras={data.obras} onListo={() => { setForm(null); setEdit(null); recargar() }} />}
        <table>
          <thead><tr><th>Patente</th><th>Vehículo</th><th className="num">Capacidad kg</th><th className="num">Costo por km</th><th>Dónde está</th><th></th></tr></thead>
          <tbody>
            {data.veh.map((v) => (
              <tr key={v.id}><td>{v.patente}</td><td>{v.descripcion}</td><td className="num">{n0(v.capacidad_kg)}</td><td className="num">{ars(costoKm(v))}</td><td>{ubic(v)}</td>
                <td><button className="link" onClick={() => { setEdit({ ...v, ubicacion_obra_id: v.ubicacion_obra_id ?? '' }); setForm('vehiculo') }}>Editar</button></td></tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">Los parámetros de costo por km (seguro, mantenimiento, consumo, gasoil) se editan también desde Configuración.</p>
      </Seccion>
    </>
  )
}

function Ubicacion({ f, set, obras }: { f: any; set: (k: string) => (e: any) => void; obras: any[] }) {
  return (
    <>
      <label>Está en obra<select value={f.ubicacion_obra_id ?? ''} onChange={set('ubicacion_obra_id')}><option value="">— no está en obra —</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select></label>
      {!f.ubicacion_obra_id && <label>Ubicación<input value={f.ubicacion ?? ''} onChange={set('ubicacion')} placeholder="Planta, taller, proveedor…" /></label>}
    </>
  )
}

function FormEquipo({ inicial, obras, onListo }: { inicial: any; obras: any[]; onListo: () => void }) {
  const [f, setF] = useState<any>(inicial ?? { tipo: 'elevador', propio: true, ubicacion: 'Planta Gualeguaychú' })
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    const { id, obras: _o, ...d } = f
    void _o
    const datos = { ...d, codigo: String(d.codigo).toUpperCase(), costo_diario: d.costo_diario ? Number(d.costo_diario) : null, ubicacion_obra_id: d.ubicacion_obra_id ? Number(d.ubicacion_obra_id) : null, ubicacion: d.ubicacion_obra_id ? null : d.ubicacion || null }
    try {
      ok(id ? await sb.from('equipos').update(datos).eq('id', id) : await sb.from('equipos').insert(datos))
      onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Código<input required value={f.codigo ?? ''} onChange={set('codigo')} placeholder="ELV-03" /></label>
      <label className="span2">Descripción<input required value={f.descripcion ?? ''} onChange={set('descripcion')} placeholder="Elevador articulado 20 m" /></label>
      <label>Tipo<select value={f.tipo} onChange={set('tipo')}>{Object.entries(TIPOS).filter(([k]) => k !== 'vehiculo').map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
      <label className="check"><input type="checkbox" checked={f.propio} onChange={set('propio')} /> Propio</label>
      {!f.propio && <label>Proveedor<input value={f.proveedor ?? ''} onChange={set('proveedor')} /></label>}
      <label>Costo diario ($)<input type="number" value={f.costo_diario ?? ''} onChange={set('costo_diario')} /></label>
      <Ubicacion f={f} set={set} obras={obras} />
      {f.id && <label className="check"><input type="checkbox" checked={f.activo} onChange={set('activo')} /> Activo</label>}
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar equipo</button></div>
    </form>
  )
}

function FormVehiculo({ inicial, obras, onListo }: { inicial: any; obras: any[]; onListo: () => void }) {
  const [f, setF] = useState<any>(inicial ?? { km_mensuales: 4000, ubicacion: 'Planta Gualeguaychú' })
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    const { id, obras: _o, ...d } = f
    void _o
    const num = (x: any) => (x === '' || x === undefined || x === null ? 0 : Number(x))
    const datos = { ...d, patente: String(d.patente).toUpperCase().replace(/\s/g, ''), capacidad_kg: num(d.capacidad_kg), costo_fijo_mensual: num(d.costo_fijo_mensual), km_mensuales: num(d.km_mensuales) || 1, consumo_l_100km: num(d.consumo_l_100km), precio_combustible: num(d.precio_combustible), ubicacion_obra_id: d.ubicacion_obra_id ? Number(d.ubicacion_obra_id) : null, ubicacion: d.ubicacion_obra_id ? null : d.ubicacion || null }
    try {
      ok(id ? await sb.from('vehiculos').update(datos).eq('id', id) : await sb.from('vehiculos').insert(datos))
      onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Patente<input required value={f.patente ?? ''} onChange={set('patente')} placeholder="AH123JK" /></label>
      <label className="span2">Descripción<input required value={f.descripcion ?? ''} onChange={set('descripcion')} placeholder="Camión con hidrogrúa" /></label>
      <label>Capacidad (kg)<input required type="number" value={f.capacidad_kg ?? ''} onChange={set('capacidad_kg')} /></label>
      <label>Fijo mensual ($)<input type="number" value={f.costo_fijo_mensual ?? ''} onChange={set('costo_fijo_mensual')} title="Seguro, mantenimiento, cubiertas, amortización" /></label>
      <label>Km por mes<input type="number" value={f.km_mensuales ?? ''} onChange={set('km_mensuales')} /></label>
      <label>Consumo (l/100 km)<input type="number" step="0.1" value={f.consumo_l_100km ?? ''} onChange={set('consumo_l_100km')} /></label>
      <label>Precio gasoil ($/l)<input type="number" value={f.precio_combustible ?? ''} onChange={set('precio_combustible')} /></label>
      <Ubicacion f={f} set={set} obras={obras} />
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar vehículo</button> <span className="muted small">Costo por km estimado: {ars(costoKm({ costo_fijo_mensual: f.costo_fijo_mensual || 0, km_mensuales: f.km_mensuales || 1, consumo_l_100km: f.consumo_l_100km || 0, precio_combustible: f.precio_combustible || 0 }))}</span></div>
    </form>
  )
}

function FormReserva({ veh, eqs, obras, onListo }: { veh: any[]; eqs: any[]; obras: any[]; onListo: () => void }) {
  const [f, setF] = useState<any>({})
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    const [t, id] = String(f.recurso).split(':')
    try {
      ok(await sb.from('reservas').insert({ equipo_id: t === 'e' ? Number(id) : null, vehiculo_id: t === 'v' ? Number(id) : null, obra_id: f.obra_id ? Number(f.obra_id) : null, desde: f.desde, hasta: f.hasta, nota: f.nota }))
      onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label className="span2">Recurso<select required onChange={set('recurso')}><option value="">Elegir…</option>
        <optgroup label="Equipos">{eqs.map((e) => <option key={e.id} value={`e:${e.id}`}>{e.codigo} · {e.descripcion}</option>)}</optgroup>
        <optgroup label="Vehículos">{veh.map((v) => <option key={v.id} value={`v:${v.id}`}>{v.patente} · {v.descripcion}</option>)}</optgroup>
      </select></label>
      <label>Obra<select onChange={set('obra_id')}><option value="">— sin obra —</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select></label>
      <label>Desde<input required type="date" onChange={set('desde')} /></label>
      <label>Hasta<input required type="date" min={f.desde} onChange={set('hasta')} /></label>
      <label className="span2">Nota<input onChange={set('nota')} /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Reservar</button></div>
    </form>
  )
}
