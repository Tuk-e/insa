import { useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import StockNav from '../components/StockNav'
import { ars, exportarCSV, fecha, hoy, n0, n2 } from '../lib/format'
import { Aviso, Cargando, Kpi, Seccion } from '../components/ui'

const FAMILIAS = ['chapa', 'perfil', 'bulon', 'consumible', 'pintura', 'cerramiento', 'otro']
const ETQ: Record<string, string> = { chapa: 'Chapa / plancha', perfil: 'Perfil', bulon: 'Bulonería', consumible: 'Consumible', pintura: 'Pintura', cerramiento: 'Cerramiento', otro: 'Otro', ingreso: 'Ingreso', transferencia: 'Transferencia', consumo: 'Consumo', ajuste: 'Ajuste' }

export default function Stock() {
  const [dep, setDep] = useState<string>('')
  const nav = useNavigate()
  const [form, setForm] = useState<'ingreso' | 'transferencia' | 'consumo' | 'material' | null>(null)
  const { data, error, recargar } = useCarga(async () => {
    const [stock, deps, mats, movs, obras] = await Promise.all([
      sb.from('v_stock').select('*').order('deposito').order('codigo').then(ok),
      sb.from('depositos').select('*').order('id').then(ok),
      sb.from('materiales').select('*').eq('activo', true).order('codigo').then(ok),
      sb.from('stock_movimientos').select('*, materiales(codigo,descripcion,unidad), origen:origen_id(nombre), destino:destino_id(nombre)').order('fecha', { ascending: false }).order('id', { ascending: false }).limit(40).then(ok),
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
    ])
    return { stock: stock as any[], deps: deps as any[], mats: mats as any[], movs: movs as any[], obras: obras as any[] }
  })
  if (!data) return <Cargando error={error} />
  const filas = data.stock.filter((s) => !dep || String(s.deposito_id) === dep)
  const porDep = data.deps.map((d) => ({ ...d, valor: data.stock.filter((s) => s.deposito_id === d.id).reduce((a, s) => a + Number(s.valor ?? 0), 0), kg: data.stock.filter((s) => s.deposito_id === d.id).reduce((a, s) => a + Number(s.kg ?? 0), 0) }))
  // Bajo mínimo: suma de todos los depósitos contra el mínimo del material
  const total: Record<number, number> = {}
  data.stock.forEach((s) => (total[s.material_id] = (total[s.material_id] ?? 0) + Number(s.cantidad)))
  const bajoMinimo = data.mats.filter((m) => m.stock_minimo && (total[m.id] ?? 0) < Number(m.stock_minimo))

  return (
    <>
      <h1>Stock</h1>
      <StockNav />
      <div className="kpis">
        {porDep.filter((d) => d.valor > 0).map((d) => (
          <button key={d.id} className={`kpi kpi-btn ${String(d.id) === dep ? 'sel' : ''}`} onClick={() => setDep(String(d.id) === dep ? '' : String(d.id))}>
            <div className="kpi-label">{d.nombre}</div>
            <div className="kpi-valor">{ars(d.valor)}</div>
            <div className="kpi-sub">{n0(d.kg)} kg</div>
          </button>
        ))}
        <Kpi label="Total valorizado" valor={ars(porDep.reduce((a, d) => a + d.valor, 0))} sub="costo promedio ponderado" />
      </div>
      {bajoMinimo.length > 0 && <Aviso tipo="alerta">Bajo el stock mínimo: {bajoMinimo.map((m) => `${m.codigo} (${n0(total[m.id] ?? 0)} de ${n0(m.stock_minimo)} ${m.unidad})`).join(' · ')}</Aviso>}

      <Seccion
        titulo={dep ? `Stock en ${data.deps.find((d) => String(d.id) === dep)?.nombre}` : 'Stock en todos los depósitos'}
        acciones={
          <>
            <select value={dep} onChange={(e) => setDep(e.target.value)}><option value="">Todos los depósitos</option>{data.deps.map((d) => <option key={d.id} value={d.id}>{d.nombre}</option>)}</select>
            <button onClick={() => setForm(form === 'ingreso' ? null : 'ingreso')}>Ingreso</button>
            <button className="sec" onClick={() => setForm(form === 'transferencia' ? null : 'transferencia')}>Transferir</button>
            <button className="sec" onClick={() => setForm(form === 'consumo' ? null : 'consumo')}>Consumo</button>
            <button className="sec" onClick={() => setForm(form === 'material' ? null : 'material')}>Nuevo material</button>
            <button className="sec" onClick={() => exportarCSV('stock', filas)}>Exportar</button>
          </>
        }
      >
        {form === 'material' && <NuevoMaterial onListo={() => { setForm(null); recargar() }} />}
        {form && form !== 'material' && <FormMovimiento tipo={form} deps={data.deps} mats={data.mats} obras={data.obras} onListo={(id) => { setForm(null); nav(`/stock/${id}/imprimir`) }} />}
        <table>
          <thead><tr>{!dep && <th>Depósito</th>}<th>Código</th><th>Material</th><th>Calidad</th><th className="num">Cantidad</th><th className="num">Kg</th><th className="num">Costo prom.</th><th className="num">Valor</th></tr></thead>
          <tbody>
            {filas.map((s) => (
              <tr key={`${s.deposito_id}-${s.material_id}`}>
                {!dep && <td>{s.deposito}</td>}
                <td>{s.codigo}</td><td>{s.descripcion}</td><td>{s.calidad ?? '—'}</td>
                <td className="num">{n2(s.cantidad)} {s.unidad}</td><td className="num">{n0(s.kg)}</td>
                <td className="num">{ars(s.costo_promedio)}</td><td className="num">{ars(s.valor)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </Seccion>

      <Seccion titulo="Últimos movimientos">
        <table>
          <thead><tr><th>Fecha</th><th>Tipo</th><th>Material</th><th className="num">Cantidad</th><th>Desde</th><th>Hacia</th><th>Referencia</th><th></th></tr></thead>
          <tbody>
            {data.movs.map((m) => (
              <tr key={m.id}><td>{fecha(m.fecha)}</td><td>{ETQ[m.tipo]}</td><td>{m.materiales.codigo} · {m.materiales.descripcion}</td><td className="num">{n2(m.cantidad)} {m.materiales.unidad}</td><td>{m.origen?.nombre ?? '—'}</td><td>{m.destino?.nombre ?? (m.tipo === 'consumo' ? 'Consumido' : '—')}</td><td className="small">{m.referencia ?? '—'}</td><td>{m.vale_id ? <Link to={`/vales/${m.vale_id}/imprimir`}>Vale</Link> : <Link to={`/stock/${m.id}/imprimir`}>PDF</Link>}</td></tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">El material que entra o se transfiere a un depósito de obra se imputa como costo de esa obra. El consumo en planta se registra con el vale de producción, que descuenta este stock.</p>
      </Seccion>
    </>
  )
}

function FormMovimiento({ tipo, deps, mats, obras, onListo }: { tipo: string; deps: any[]; mats: any[]; obras: any[]; onListo: (id: number) => void }) {
  const [f, setF] = useState<any>({ fecha: hoy() })
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const mat = mats.find((m) => String(m.id) === String(f.material_id))
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      const mov: any = ok(await sb.from('stock_movimientos').insert({
        tipo, fecha: f.fecha, material_id: Number(f.material_id), cantidad: Number(f.cantidad), referencia: f.referencia,
        origen_id: tipo === 'ingreso' ? null : Number(f.origen_id), destino_id: tipo === 'consumo' ? null : Number(f.destino_id),
        costo_unitario: tipo === 'ingreso' ? Number(f.costo_unitario) : null, obra_id: f.obra_id ? Number(f.obra_id) : null,
      }).select('id').single())
      onListo(mov.id)
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Fecha<input type="date" value={f.fecha} onChange={set('fecha')} /></label>
      <label className="span2">Material<select required onChange={set('material_id')}><option value="">Elegir…</option>{mats.map((m) => <option key={m.id} value={m.id}>{m.codigo} · {m.descripcion}</option>)}</select></label>
      {tipo !== 'ingreso' && <label>Desde<select required onChange={set('origen_id')}><option value="">Elegir…</option>{deps.map((d) => <option key={d.id} value={d.id}>{d.nombre}</option>)}</select></label>}
      {tipo !== 'consumo' && <label>{tipo === 'ingreso' ? 'Ingresa a' : 'Hacia'}<select required onChange={set('destino_id')}><option value="">Elegir…</option>{deps.map((d) => <option key={d.id} value={d.id}>{d.nombre}</option>)}</select></label>}
      <label>Cantidad{mat && ` (${mat.unidad})`}<input required type="number" step="0.001" min="0.001" onChange={set('cantidad')} /></label>
      {tipo === 'ingreso' && <label>Costo unitario ($ por {mat?.unidad ?? 'unidad'})<input required type="number" step="0.01" onChange={set('costo_unitario')} /></label>}
      {tipo === 'consumo' && <label>Imputar a obra<select onChange={set('obra_id')}><option value="">— gasto general —</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo}</option>)}</select></label>}
      <label className="span2">Referencia<input onChange={set('referencia')} placeholder={tipo === 'ingreso' ? 'Remito del proveedor, OC…' : 'Remito interno, motivo…'} /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Registrar {ETQ[tipo].toLowerCase()}</button></div>
    </form>
  )
}

function NuevoMaterial({ onListo }: { onListo: () => void }) {
  const [f, setF] = useState<any>({ familia: 'chapa', unidad: 'u' })
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      ok(await sb.from('materiales').insert({ ...f, codigo: String(f.codigo).toUpperCase(), kg_por_unidad: f.kg_por_unidad ? Number(f.kg_por_unidad) : null, stock_minimo: f.stock_minimo ? Number(f.stock_minimo) : null }))
      onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Código<input required onChange={set('codigo')} placeholder="PL-190" /></label>
      <label className="span2">Descripción<input required onChange={set('descripcion')} placeholder="Plancha 19 mm 1500×6000" /></label>
      <label>Familia<select value={f.familia} onChange={set('familia')}>{FAMILIAS.map((x) => <option key={x} value={x}>{ETQ[x]}</option>)}</select></label>
      <label>Unidad<select value={f.unidad} onChange={set('unidad')}>{['u', 'kg', 'm', 'm²', 'l'].map((u) => <option key={u}>{u}</option>)}</select></label>
      <label>Kg por unidad<input type="number" step="0.001" onChange={set('kg_por_unidad')} /></label>
      <label>Calidad<input onChange={set('calidad')} placeholder="F-24" /></label>
      <label>Stock mínimo<input type="number" onChange={set('stock_minimo')} /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Agregar material</button></div>
    </form>
  )
}
