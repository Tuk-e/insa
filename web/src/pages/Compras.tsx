import { Fragment, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { useAuth } from '../lib/auth'
import { ars, et, exportarCSV, fecha, hoy, n2, RUBROS, usd } from '../lib/format'
import { subirFoto } from '../lib/fotos'
import { Aviso, Cargando, Kpi, Seccion } from '../components/ui'
import { CampoFoto } from '../components/Foto'
import StockNav from '../components/StockNav'

export const ESTADO_OC: Record<string, string> = { borrador: 'Borrador', aprobada: 'Aprobada', enviada: 'Enviada al proveedor', parcial: 'Recibida en parte', recibida: 'Recibida', anulada: 'Anulada' }
const ABIERTAS = ['aprobada', 'enviada', 'parcial']
const plata = (v: unknown, moneda: string) => (moneda === 'USD' ? usd(v as number) : ars(v as number))

export default function Compras() {
  const { perfil } = useAuth()
  const [filtro, setFiltro] = useState('abiertas')
  const [abierta, setAbierta] = useState<number | null>(null)
  const [form, setForm] = useState<'oc' | 'proveedor' | null>(null)
  const [aviso, setAviso] = useState<string | null>(null)
  const { data, error, recargar } = useCarga(async () => {
    const [ocs, items, provs, mats, obras, deps] = await Promise.all([
      sb.from('v_ordenes_compra').select('*').order('numero', { ascending: false }).then(ok),
      sb.from('v_oc_items').select('*').order('id').then(ok),
      sb.from('proveedores').select('*').order('razon_social').then(ok),
      sb.from('materiales').select('*').eq('activo', true).order('codigo').then(ok),
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
      sb.from('depositos').select('*').order('id').then(ok),
    ])
    return { ocs: ocs as any[], items: items as any[], provs: provs as any[], mats: mats as any[], obras: obras as any[], deps: deps as any[] }
  })
  if (!data) return <Cargando error={error} />

  const filas = data.ocs.filter((o) => (filtro === 'abiertas' ? ABIERTAS.includes(o.estado) || o.estado === 'borrador' : filtro === 'todas' ? true : o.estado === filtro))
  const abiertas = data.ocs.filter((o) => ABIERTAS.includes(o.estado))
  const pendienteArs = abiertas.reduce((a, o) => a + Number(o.total_pendiente) * (o.moneda === 'USD' ? Number(o.tc ?? 0) : 1), 0)
  const atrasadas = data.ocs.filter((o) => o.atrasada)
  const borradores = data.ocs.filter((o) => o.estado === 'borrador')

  const accion = async (fn: () => Promise<unknown>, msg: string) => {
    setAviso(null)
    try { await fn(); setAviso(msg); recargar() } catch (e) { setAviso('Error: ' + (e as Error).message) }
  }

  return (
    <>
      <h1>Stock</h1>
      <StockNav />
      <div className="kpis">
        <Kpi label="OC abiertas" valor={abiertas.length} sub="aprobadas sin recibir completas" />
        <Kpi label="Pendiente de recibir" valor={ars(pendienteArs)} sub="en pesos, USD al TC de la OC" />
        <Kpi label="Atrasadas" valor={atrasadas.length} tono={atrasadas.length ? 'rojo' : undefined} sub="pasó la fecha de entrega" />
        <Kpi label="Para aprobar" valor={borradores.length} tono={borradores.length ? 'amarillo' : undefined} sub="órdenes en borrador" />
      </div>
      {aviso && <Aviso tipo={aviso.startsWith('Error') ? 'error' : 'ok'}>{aviso.replace(/^Error: /, '')}</Aviso>}
      {atrasadas.length > 0 && <Aviso tipo="alerta">Entregas atrasadas: {atrasadas.map((o) => `OC ${o.numero} (${o.proveedor}, vencía ${fecha(o.fecha_entrega)})`).join(' · ')}</Aviso>}

      <Seccion
        titulo="Órdenes de compra"
        acciones={
          <>
            <select value={filtro} onChange={(e) => setFiltro(e.target.value)}>
              <option value="abiertas">Abiertas y borradores</option>
              {Object.keys(ESTADO_OC).map((k) => <option key={k} value={k}>{ESTADO_OC[k]}</option>)}
              <option value="todas">Todas</option>
            </select>
            <button onClick={() => setForm(form === 'oc' ? null : 'oc')}>Nueva orden de compra</button>
            <button className="sec" onClick={() => exportarCSV('ordenes_compra', filas)}>Exportar</button>
          </>
        }
      >
        {form === 'oc' && <NuevaOC data={data} onListo={(n) => { setForm(null); setAviso(`OC N° ${n} creada en borrador. Tiene que aprobarla otra persona.`); recargar() }} />}
        <table>
          <thead><tr><th>N°</th><th>Fecha</th><th>Proveedor</th><th>Destino</th><th>Entrega</th><th className="num">Total</th><th className="num">Pendiente</th><th>Estado</th><th></th></tr></thead>
          <tbody>
            {filas.map((o) => (
              <Fragment key={o.id}>
                <tr className={abierta === o.id ? 'sel' : ''}>
                  <td><button className="link" onClick={() => setAbierta(abierta === o.id ? null : o.id)}>{String(o.numero).padStart(5, '0')}</button></td>
                  <td>{fecha(o.fecha)}</td>
                  <td>{o.proveedor}</td>
                  <td>{o.obra_codigo ? `Obra ${o.obra_codigo}` : 'Stock general'}{o.deposito ? ` · ${o.deposito}` : ''}</td>
                  <td className={o.atrasada ? 'rojo' : ''}>{fecha(o.fecha_entrega)}</td>
                  <td className="num">{plata(o.total, o.moneda)}</td>
                  <td className="num">{plata(o.total_pendiente, o.moneda)}</td>
                  <td><span className={`chip c-oc-${o.estado}`}>{ESTADO_OC[o.estado]}</span></td>
                  <td className="acciones-fila">
                    {o.estado === 'borrador' && <button className="sec" disabled={o.creada_por === perfil?.id} title={o.creada_por === perfil?.id ? 'La aprueba otra persona' : ''} onClick={() => accion(async () => ok(await sb.rpc('aprobar_oc', { p_oc: o.id })), `OC N° ${o.numero} aprobada.`)}>Aprobar</button>}
                    {o.estado === 'aprobada' && <button className="sec" onClick={() => accion(async () => ok(await sb.from('ordenes_compra').update({ estado: 'enviada' }).eq('id', o.id)), `OC N° ${o.numero} marcada como enviada.`)}>Enviada</button>}
                    {ABIERTAS.includes(o.estado) && <button onClick={() => setAbierta(o.id)}>Recibir</button>}
                    <Link className="boton sec" to={`/compras/${o.id}/imprimir`}>PDF</Link>
                  </td>
                </tr>
                {abierta === o.id && (
                  <tr className="detalle"><td colSpan={9}>
                    <DetalleOC oc={o} items={data.items.filter((i) => i.oc_id === o.id)} deps={data.deps}
                      onAnular={() => accion(async () => ok(await sb.from('ordenes_compra').update({ estado: 'anulada' }).eq('id', o.id)), `OC N° ${o.numero} anulada.`)}
                      onRecibido={(m) => { setAviso(m); recargar() }} />
                  </td></tr>
                )}
              </Fragment>
            ))}
            {filas.length === 0 && <tr><td colSpan={9} className="muted">No hay órdenes con ese filtro.</td></tr>}
          </tbody>
        </table>
        <p className="muted nota">Circuito: quien carga la OC no la aprueba. Al recibir contra el remito del proveedor, el material de catálogo entra al depósito al precio de la OC (si es un depósito de obra, se imputa a esa obra); un servicio o alquiler se carga directo como costo de la obra.</p>
      </Seccion>

      <Seccion titulo="Proveedores" acciones={<button className="sec" onClick={() => setForm(form === 'proveedor' ? null : 'proveedor')}>Nuevo proveedor</button>}>
        {form === 'proveedor' && <NuevoProveedor onListo={() => { setForm(null); recargar() }} />}
        <table>
          <thead><tr><th>Razón social</th><th>CUIT</th><th>Rubro</th><th>Contacto</th><th>Teléfono</th><th>Email</th><th>Condición de pago</th></tr></thead>
          <tbody>
            {data.provs.map((p) => <tr key={p.id}><td>{p.razon_social}</td><td>{p.cuit ?? '—'}</td><td>{p.rubro ?? '—'}</td><td>{p.contacto ?? '—'}</td><td>{p.telefono ?? '—'}</td><td>{p.email ?? '—'}</td><td>{p.condicion_pago ?? '—'}</td></tr>)}
          </tbody>
        </table>
      </Seccion>
    </>
  )
}

function DetalleOC({ oc, items, deps, onAnular, onRecibido }: { oc: any; items: any[]; deps: any[]; onAnular: () => void; onRecibido: (m: string) => void }) {
  const puedeRecibir = ABIERTAS.includes(oc.estado)
  const nav = useNavigate()
  const { data: recs } = useCarga(async () => ok(await sb.from('recepciones').select('id, fecha, remito_proveedor').eq('oc_id', oc.id).order('id')) as any[], [oc.id])
  const [cant, setCant] = useState<Record<number, string>>(Object.fromEntries(items.map((i) => [i.id, String(Number(i.pendiente))])))
  const [f, setF] = useState<any>({ fecha: hoy(), deposito_id: oc.deposito_id ?? '' })
  const [foto, setFoto] = useState<File | null>(null)
  const [err, setErr] = useState<string | null>(null)
  const hayMaterial = items.some((i) => i.material_id && Number(cant[i.id]) > 0)
  const recibir = async (e: React.FormEvent) => {
    e.preventDefault()
    setErr(null)
    const lineas = items.filter((i) => Number(cant[i.id]) > 0)
    if (!lineas.length) return setErr('Indicá qué cantidades llegaron.')
    try {
      const ruta = foto ? await subirFoto(foto, 'recepciones') : null
      const recId = ok(await sb.rpc('recibir_oc', { p: { oc_id: oc.id, fecha: f.fecha, deposito_id: f.deposito_id ? Number(f.deposito_id) : null, remito_proveedor: f.remito_proveedor || null, observaciones: f.observaciones || null, foto: ruta,
        items: lineas.map((i) => ({ oc_item_id: i.id, cantidad: Number(cant[i.id]) })) } })) as number
      nav(`/recepciones/${recId}/imprimir`)
      onRecibido(`Recepción de la OC N° ${oc.numero} registrada.`)
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <div className="detalle-oc">
      <div className="small muted">
        Moneda {oc.moneda}{oc.tc ? ` · TC pactado ${n2(oc.tc)}` : ''} · Condición: {oc.condicion_pago ?? '—'} · Cargó {oc.creada_por_nombre ?? '—'} · Aprobó {oc.aprobada_por_nombre ?? (oc.estado === 'borrador' ? 'pendiente' : '—')}
        {oc.observaciones && <> · {oc.observaciones}</>}
      </div>
      {recs && recs.length > 0 && <div className="small">Recepciones: {recs.map((r) => <Link key={r.id} to={`/recepciones/${r.id}/imprimir`} style={{ marginRight: 10 }}>{fecha(r.fecha)} · {r.remito_proveedor} (PDF)</Link>)}</div>}
      <form onSubmit={recibir}>
        <table>
          <thead><tr><th>Ítem</th><th>Va a</th><th className="num">Pedido</th><th className="num">Precio unit.</th><th className="num">Recibido</th><th className="num">Pendiente</th>{puedeRecibir && <th className="num">Llega ahora</th>}</tr></thead>
          <tbody>
            {items.map((i) => (
              <tr key={i.id}>
                <td>{i.material_codigo ? `${i.material_codigo} · ` : ''}{i.descripcion}</td>
                <td className="small">{i.material_id ? 'Stock' : `Costo de obra (${et(i.rubro)})`}</td>
                <td className="num">{n2(i.cantidad)} {i.unidad}</td>
                <td className="num">{plata(i.precio_unitario, oc.moneda)}</td>
                <td className="num">{n2(i.recibido)}</td>
                <td className="num">{n2(i.pendiente)}</td>
                {puedeRecibir && <td className="num"><input type="number" step="0.001" min="0" max={i.pendiente} value={cant[i.id] ?? ''} onChange={(e) => setCant({ ...cant, [i.id]: e.target.value })} style={{ width: 90 }} /></td>}
              </tr>
            ))}
          </tbody>
        </table>
        {puedeRecibir && (
          <div className="form-grid">
            <label>Fecha de recepción<input type="date" value={f.fecha} onChange={(e) => setF({ ...f, fecha: e.target.value })} /></label>
            <label>Remito del proveedor<input required value={f.remito_proveedor ?? ''} onChange={(e) => setF({ ...f, remito_proveedor: e.target.value })} placeholder="R 0003-00012345" /></label>
            {hayMaterial && <label>Ingresa al depósito<select required value={f.deposito_id} onChange={(e) => setF({ ...f, deposito_id: e.target.value })}><option value="">Elegir…</option>{deps.map((d) => <option key={d.id} value={d.id}>{d.nombre}</option>)}</select></label>}
            <CampoFoto label="Foto del remito" onChange={setFoto} />
            <label className="span2">Observaciones (faltantes, daños)<input value={f.observaciones ?? ''} onChange={(e) => setF({ ...f, observaciones: e.target.value })} /></label>
            {err && <div className="error span">{err}</div>}
            <div className="span"><button type="submit">Registrar recepción</button> {oc.estado !== 'parcial' && <button type="button" className="sec" onClick={onAnular}>Anular OC</button>}</div>
          </div>
        )}
        {oc.estado === 'borrador' && <div><button type="button" className="sec" onClick={onAnular}>Anular OC</button></div>}
      </form>
    </div>
  )
}

type Linea = { material_id: string; descripcion: string; cantidad: string; unidad: string; precio_unitario: string; rubro: string }
const lineaVacia = (): Linea => ({ material_id: '', descripcion: '', cantidad: '', unidad: 'u', precio_unitario: '', rubro: 'otros' })

function NuevaOC({ data, onListo }: { data: any; onListo: (numero: number) => void }) {
  const [f, setF] = useState<any>({ fecha: hoy(), moneda: 'ARS' })
  const [lineas, setLineas] = useState<Linea[]>([lineaVacia()])
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const setL = (i: number, k: keyof Linea, v: string) => {
    const n = [...lineas]
    n[i] = { ...n[i], [k]: v }
    if (k === 'material_id') {
      const m = data.mats.find((x: any) => String(x.id) === v)
      if (m) n[i] = { ...n[i], descripcion: m.descripcion + (m.calidad ? ` ${m.calidad}` : ''), unidad: m.unidad }
    }
    setLineas(n)
  }
  const prov = data.provs.find((p: any) => String(p.id) === String(f.proveedor_id))
  const total = lineas.reduce((a, l) => a + Number(l.cantidad || 0) * Number(l.precio_unitario || 0), 0)
  const depsSugeridos = f.obra_id ? data.deps.filter((d: any) => !d.obra_id || String(d.obra_id) === String(f.obra_id)) : data.deps.filter((d: any) => !d.obra_id)
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    setErr(null)
    const validas = lineas.filter((l) => l.descripcion && Number(l.cantidad) > 0)
    if (!validas.length) return setErr('Cargá al menos un ítem con cantidad.')
    if (!f.obra_id && validas.some((l) => !l.material_id)) return setErr('Un ítem que no es material de stock (servicio, alquiler) necesita que la OC esté imputada a una obra.')
    try {
      const numero = ok(await sb.rpc('crear_oc', { p: {
        fecha: f.fecha, proveedor_id: Number(f.proveedor_id), obra_id: f.obra_id ? Number(f.obra_id) : null, deposito_id: f.deposito_id ? Number(f.deposito_id) : null,
        moneda: f.moneda, tc: f.moneda === 'USD' && f.tc ? Number(f.tc) : null, fecha_entrega: f.fecha_entrega, condicion_pago: f.condicion_pago ?? prov?.condicion_pago ?? null, observaciones: f.observaciones,
        items: validas.map((l) => ({ material_id: l.material_id ? Number(l.material_id) : null, descripcion: l.descripcion, cantidad: Number(l.cantidad), unidad: l.unidad, precio_unitario: Number(l.precio_unitario || 0), rubro: l.rubro })),
      } })) as number
      onListo(numero)
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Fecha<input type="date" value={f.fecha} onChange={set('fecha')} /></label>
      <label className="span2">Proveedor<select required onChange={set('proveedor_id')}><option value="">Elegir…</option>{data.provs.filter((p: any) => p.activo).map((p: any) => <option key={p.id} value={p.id}>{p.razon_social}{p.rubro ? ` · ${p.rubro}` : ''}</option>)}</select></label>
      <label>Imputar a<select onChange={set('obra_id')}><option value="">Stock general</option>{data.obras.map((o: any) => <option key={o.id} value={o.id}>Obra {o.codigo} · {o.nombre}</option>)}</select></label>
      <label>Se recibe en<select onChange={set('deposito_id')}><option value="">Definir al recibir</option>{depsSugeridos.map((d: any) => <option key={d.id} value={d.id}>{d.nombre}</option>)}</select></label>
      <label>Entrega pactada<input type="date" onChange={set('fecha_entrega')} /></label>
      <label>Moneda<select value={f.moneda} onChange={set('moneda')}><option>ARS</option><option>USD</option></select></label>
      {f.moneda === 'USD' && <label>TC pactado (opcional)<input type="number" step="0.01" onChange={set('tc')} placeholder="vacío = TC del día de recepción" /></label>}
      <label>Condición de pago<input onChange={set('condicion_pago')} placeholder={prov?.condicion_pago ?? 'Contado, 30 días…'} /></label>
      <label className="span2">Observaciones<input onChange={set('observaciones')} /></label>
      <div className="span">
        <table>
          <thead><tr><th>Material del catálogo</th><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Precio unit. ({f.moneda})</th><th>Rubro si no es stock</th><th className="num">Subtotal</th><th></th></tr></thead>
          <tbody>
            {lineas.map((l, i) => (
              <tr key={i}>
                <td><select value={l.material_id} onChange={(e) => setL(i, 'material_id', e.target.value)}><option value="">— servicio / otro —</option>{data.mats.map((m: any) => <option key={m.id} value={m.id}>{m.codigo}</option>)}</select></td>
                <td><input value={l.descripcion} onChange={(e) => setL(i, 'descripcion', e.target.value)} placeholder="Alquiler, flete, material…" /></td>
                <td className="num"><input type="number" step="0.001" min="0" value={l.cantidad} onChange={(e) => setL(i, 'cantidad', e.target.value)} style={{ width: 90 }} /></td>
                <td><input value={l.unidad} onChange={(e) => setL(i, 'unidad', e.target.value)} style={{ width: 70 }} /></td>
                <td className="num"><input type="number" step="0.01" min="0" value={l.precio_unitario} onChange={(e) => setL(i, 'precio_unitario', e.target.value)} style={{ width: 120 }} /></td>
                <td>{l.material_id ? <span className="muted small">va a stock</span> : <select value={l.rubro} onChange={(e) => setL(i, 'rubro', e.target.value)}>{RUBROS.map((r) => <option key={r} value={r}>{et(r)}</option>)}</select>}</td>
                <td className="num">{plata(Number(l.cantidad || 0) * Number(l.precio_unitario || 0), f.moneda)}</td>
                <td><button type="button" className="link" onClick={() => setLineas(lineas.length > 1 ? lineas.filter((_, j) => j !== i) : [lineaVacia()])}>Quitar</button></td>
              </tr>
            ))}
            <tr className="total"><td colSpan={6}><button type="button" className="sec" onClick={() => setLineas([...lineas, lineaVacia()])}>Agregar ítem</button></td><td className="num">{plata(total, f.moneda)}</td><td></td></tr>
          </tbody>
        </table>
      </div>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar en borrador</button> <span className="muted small">Después la aprueba otra persona y se puede imprimir para mandar al proveedor.</span></div>
    </form>
  )
}

function NuevoProveedor({ onListo }: { onListo: () => void }) {
  const [f, setF] = useState<any>({})
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      ok(await sb.from('proveedores').insert({ ...f, cuit: f.cuit ? String(f.cuit).replace(/\D/g, '') : null }))
      onListo()
    } catch (er) { setErr(String((er as Error).message).includes('cuit') ? 'El CUIT no es válido (revisá el dígito verificador).' : (er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label className="span2">Razón social<input required onChange={set('razon_social')} /></label>
      <label>CUIT<input onChange={set('cuit')} placeholder="30-12345678-9" /></label>
      <label>Rubro<input onChange={set('rubro')} placeholder="Acero, bulonería, alquiler…" /></label>
      <label>Contacto<input onChange={set('contacto')} /></label>
      <label>Teléfono<input onChange={set('telefono')} /></label>
      <label>Email<input type="email" onChange={set('email')} /></label>
      <label>Condición de pago<input onChange={set('condicion_pago')} placeholder="Contado, 30 días…" /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Agregar proveedor</button></div>
    </form>
  )
}
