import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { et, fecha, hoy, n0, RUBROS } from '../lib/format'

const ESTADOS_OBRA = ['cotizacion', 'adjudicada', 'en_curso', 'terminada', 'cerrada']

/** Edición de los datos generales de la obra */
export function EditarObra({ obraId, onListo }: { obraId: number; onListo: () => void }) {
  const { data } = useCarga(async () => {
    const [o, c] = await Promise.all([
      sb.from('obras').select('*').eq('id', obraId).single().then(ok),
      sb.from('clientes').select('id,razon_social').order('razon_social').then(ok),
    ])
    return { o: o as any, c: c as any[] }
  }, [obraId])
  const [f, setF] = useState<any>(null)
  const [err, setErr] = useState<string | null>(null)
  if (!data) return null
  const v = f ?? data.o
  const set = (k: string) => (e: any) => setF({ ...v, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value === '' ? null : e.target.value })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    const { id, creado_en, actualizado_en, responsable_id, ...cambios } = v
    void id; void creado_en; void actualizado_en; void responsable_id
    try {
      ok(await sb.from('obras').update(cambios).eq('id', obraId))
      onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Nombre<input required value={v.nombre} onChange={set('nombre')} /></label>
      <label>Cliente<select value={v.cliente_id} onChange={set('cliente_id')}>{data.c.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}</select></label>
      <label>Estado<select value={v.estado} onChange={set('estado')}>{ESTADOS_OBRA.map((s) => <option key={s} value={s}>{et(s)}</option>)}</select></label>
      <label>Localidad<input required value={v.localidad} onChange={set('localidad')} /></label>
      <label>Provincia<input required value={v.provincia} onChange={set('provincia')} /></label>
      <label>Km desde planta<input type="number" value={v.km_desde_planta ?? ''} onChange={set('km_desde_planta')} /></label>
      <label>Moneda del contrato<select value={v.moneda_contrato} onChange={set('moneda_contrato')}><option>USD</option><option>ARS</option></select></label>
      <label>Monto del contrato<input type="number" step="0.01" value={v.monto_contrato ?? ''} onChange={set('monto_contrato')} /></label>
      {v.moneda_contrato === 'ARS' && <label>TC de referencia<input type="number" step="0.01" value={v.tc_contrato ?? ''} onChange={set('tc_contrato')} /></label>}
      <label>Kg previstos<input type="number" value={v.kg_previstos ?? ''} onChange={set('kg_previstos')} /></label>
      <label>m² cubiertos<input type="number" value={v.m2_cubiertos ?? ''} onChange={set('m2_cubiertos')} /></label>
      <label>Inicio<input type="date" value={v.fecha_inicio ?? ''} onChange={set('fecha_inicio')} /></label>
      <label>Fin previsto<input type="date" value={v.fecha_fin_prevista ?? ''} onChange={set('fecha_fin_prevista')} /></label>
      <label className="check"><input type="checkbox" checked={v.requiere_cot} onChange={set('requiere_cot')} /> El destino exige COT</label>
      <label className="span">Notas<textarea rows={2} value={v.notas ?? ''} onChange={set('notas')} /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar obra</button> <button type="button" className="link" onClick={onListo}>Cancelar</button></div>
    </form>
  )
}

/** Presupuesto base por rubro: agregar y quitar líneas */
export function EditarPresupuesto({ obraId, onListo }: { obraId: number; onListo: () => void }) {
  const { data, recargar } = useCarga(async () => ok(await sb.from('presupuesto_items').select('*').eq('obra_id', obraId).order('rubro')) as any[], [obraId])
  const [f, setF] = useState<any>({ rubro: 'acero', moneda: 'USD', fecha: hoy() })
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const agregar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      ok(await sb.from('presupuesto_items').insert({ ...f, obra_id: obraId, monto: Number(f.monto), tc: f.tc ? Number(f.tc) : null }))
      setF({ ...f, monto: '', descripcion: '' })
      recargar(); onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  const quitar = async (id: number) => {
    if (!confirm('¿Quitar esta línea del presupuesto?')) return
    ok(await sb.from('presupuesto_items').delete().eq('id', id))
    recargar(); onListo()
  }
  return (
    <div className="caja-form">
      <table>
        <thead><tr><th>Rubro</th><th>Detalle</th><th>Moneda</th><th className="num">Monto</th><th className="num">TC</th><th>Fecha</th><th></th></tr></thead>
        <tbody>
          {(data ?? []).map((p) => (
            <tr key={p.id}><td>{et(p.rubro)}</td><td>{p.descripcion ?? '—'}</td><td>{p.moneda}</td><td className="num">{n0(p.monto)}</td><td className="num">{p.tc ? n0(p.tc) : '—'}</td><td>{fecha(p.fecha)}</td><td><button className="link" onClick={() => quitar(p.id)}>Quitar</button></td></tr>
          ))}
        </tbody>
      </table>
      <form className="form-grid" onSubmit={agregar}>
        <label>Rubro<select value={f.rubro} onChange={set('rubro')}>{RUBROS.filter((r) => r !== 'improductivo').map((r) => <option key={r} value={r}>{et(r)}</option>)}</select></label>
        <label>Detalle<input value={f.descripcion ?? ''} onChange={set('descripcion')} /></label>
        <label>Moneda<select value={f.moneda} onChange={set('moneda')}><option>USD</option><option>ARS</option></select></label>
        <label>Monto<input required type="number" step="0.01" min="0" value={f.monto ?? ''} onChange={set('monto')} /></label>
        {f.moneda === 'USD' && <label>Tipo de cambio<input required type="number" step="0.01" value={f.tc ?? ''} onChange={set('tc')} /></label>}
        <label>Fecha<input type="date" value={f.fecha} onChange={set('fecha')} /></label>
        {err && <div className="error span">{err}</div>}
        <div><button type="submit">Agregar al presupuesto</button></div>
      </form>
    </div>
  )
}

/** Alta de etapas del plan */
export function NuevaEtapa({ obraId, siguiente, onListo }: { obraId: number; siguiente: number; onListo: () => void }) {
  const [abierta, setAbierta] = useState(false)
  const [f, setF] = useState<any>({ peso: 10 })
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  if (!abierta) return <button className="sec" onClick={() => setAbierta(true)}>Agregar etapa</button>
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      ok(await sb.from('obra_etapas').insert({ ...f, obra_id: obraId, orden: siguiente, peso: Number(f.peso) }))
      setAbierta(false); onListo()
    } catch (er) { alert((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label className="span2">Etapa<input required onChange={set('etapa')} placeholder="Fabricación, Montaje, Cerramientos…" /></label>
      <label>Peso (%)<input required type="number" min={1} value={f.peso} onChange={set('peso')} /></label>
      <label>Inicio plan<input required type="date" onChange={set('fecha_inicio_plan')} /></label>
      <label>Fin plan<input required type="date" onChange={set('fecha_fin_plan')} /></label>
      <div className="span"><button type="submit">Agregar</button> <button type="button" className="link" onClick={() => setAbierta(false)}>Cancelar</button></div>
    </form>
  )
}
