import { useState } from 'react'
import { Link } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { fecha, n0, usd } from '../lib/format'
import { Cargando, Estado, Seccion } from '../components/ui'
import Clientes from './Clientes'

export default function Obras() {
  const [nueva, setNueva] = useState(false)
  const { data, error, recargar } = useCarga(async () => {
    const [obras, clientes] = await Promise.all([
      sb.from('v_tablero_obras').select('*').order('codigo').then(ok),
      sb.from('clientes').select('*').order('razon_social').then(ok),
    ])
    return { obras: obras as any[], clientes: clientes as any[] }
  })
  if (!data) return <Cargando error={error} />

  return (
    <>
      <h1>Obras</h1>
      <Seccion titulo="Listado" acciones={<button onClick={() => setNueva(!nueva)}>{nueva ? 'Cancelar' : 'Nueva obra'}</button>}>
        {nueva && <NuevaObra clientes={data.clientes} onListo={() => { setNueva(false); recargar() }} />}
        <table>
          <thead>
            <tr><th>Código</th><th>Obra</th><th>Cliente</th><th>Ubicación</th><th>Estado</th><th>Contrato</th><th className="num">Kg previstos</th><th>Inicio</th><th>Fin previsto</th></tr>
          </thead>
          <tbody>
            {data.obras.map((o) => (
              <tr key={o.id}>
                <td><Link to={`/obras/${o.id}`}>{o.codigo}</Link></td>
                <td>{o.nombre}</td>
                <td>{o.cliente}</td>
                <td>{o.localidad}, {o.provincia}</td>
                <td><Estado v={o.estado} /></td>
                <td>{o.moneda_contrato === 'USD' ? usd(o.monto_contrato) : `$ ${n0(o.monto_contrato)}`}</td>
                <td className="num">{n0(o.kg_previstos)}</td>
                <td>{fecha(o.fecha_inicio)}</td>
                <td>{fecha(o.fecha_fin_prevista)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </Seccion>
      <Clientes />
    </>
  )
}

function NuevaObra({ clientes, onListo }: { clientes: any[]; onListo: () => void }) {
  const [f, setF] = useState<any>({ moneda_contrato: 'USD', estado: 'adjudicada', requiere_cot: true })
  const [nuevoCliente, setNuevoCliente] = useState('')
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value || null })

  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      let cliente_id = f.cliente_id
      if (!cliente_id && nuevoCliente) {
        const c: any = ok(await sb.from('clientes').insert({ razon_social: nuevoCliente }).select().single())
        cliente_id = c.id
      }
      ok(await sb.from('obras').insert({ ...f, cliente_id, codigo: String(f.codigo).toUpperCase() }))
      onListo()
    } catch (e) {
      setErr((e as Error).message)
    }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Código<input required maxLength={6} onChange={set('codigo')} placeholder="BER" /></label>
      <label>Nombre<input required onChange={set('nombre')} /></label>
      <label>Cliente
        <select onChange={set('cliente_id')}>
          <option value="">— nuevo cliente —</option>
          {clientes.map((c) => <option key={c.id} value={c.id}>{c.razon_social}</option>)}
        </select>
      </label>
      {!f.cliente_id && <label>Nuevo cliente<input value={nuevoCliente} onChange={(e) => setNuevoCliente(e.target.value)} /></label>}
      <label>Localidad<input required onChange={set('localidad')} /></label>
      <label>Provincia<input required onChange={set('provincia')} /></label>
      <label>Km desde planta<input type="number" onChange={set('km_desde_planta')} /></label>
      <label>Moneda del contrato
        <select value={f.moneda_contrato} onChange={set('moneda_contrato')}><option>USD</option><option>ARS</option></select>
      </label>
      <label>Monto del contrato<input type="number" step="0.01" onChange={set('monto_contrato')} /></label>
      {f.moneda_contrato === 'ARS' && <label>TC de referencia<input type="number" step="0.01" onChange={set('tc_contrato')} /></label>}
      <label>Kg previstos<input type="number" onChange={set('kg_previstos')} /></label>
      <label>Inicio<input type="date" onChange={set('fecha_inicio')} /></label>
      <label>Fin previsto<input type="date" onChange={set('fecha_fin_prevista')} /></label>
      <label className="check"><input type="checkbox" checked={f.requiere_cot} onChange={set('requiere_cot')} /> El destino exige COT</label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar obra</button></div>
    </form>
  )
}
