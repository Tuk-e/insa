import { useState } from 'react'
import { Link } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, fecha, fechaHora, n0 } from '../lib/format'
import { Cargando, Estado, Seccion } from '../components/ui'

export default function Partes() {
  const [obra, setObra] = useState('')
  const { data, error } = useCarga(async () => {
    let q = sb.from('v_parte_costos').select('*').order('fecha', { ascending: false }).limit(120)
    if (obra) q = q.eq('obra_id', obra)
    const [partes, obras, meta] = await Promise.all([
      q.then(ok),
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
      sb.from('partes').select('id,cargado_en').then(ok),
    ])
    const cargado = Object.fromEntries((meta as any[]).map((m) => [m.id, m.cargado_en]))
    return { partes: partes as any[], obras: obras as any[], cargado }
  }, [obra])
  if (!data) return <Cargando error={error} />
  const cod = Object.fromEntries(data.obras.map((o) => [o.id, o.codigo]))

  return (
    <>
      <h1>Parte diario</h1>
      <Seccion
        titulo="Partes cargados"
        acciones={
          <>
            <select value={obra} onChange={(e) => setObra(e.target.value)}>
              <option value="">Todas las obras</option>
              {data.obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}
            </select>
            <Link className="boton" to="/partes/nuevo">Cargar parte</Link>
          </>
        }
      >
        <table>
          <thead><tr><th>Fecha</th><th>Obra</th><th className="num">Presentes</th><th className="num">HH</th><th className="num">HH perdidas</th><th className="num">Kg montados</th><th className="num">Costo MO</th><th>Cargado</th><th>Estado</th><th></th></tr></thead>
          <tbody>
            {data.partes.map((p) => {
              const tarde = new Date(data.cargado[p.parte_id]).getTime() > new Date(p.fecha + 'T12:00:00-03:00').getTime() + 86400000
              return (
                <tr key={p.parte_id}>
                  <td><Link to={`/partes/${p.parte_id}`}>{fecha(p.fecha)}</Link></td>
                  <td>{cod[p.obra_id] ?? p.obra_id}</td>
                  <td className="num">{p.presentes}</td>
                  <td className="num">{n0(p.hh_trabajadas)}</td>
                  <td className={`num ${Number(p.hh_perdidas) > 0 ? 'amarillo' : ''}`}>{n0(p.hh_perdidas)}</td>
                  <td className="num">{n0(p.kg_montados)}</td>
                  <td className="num">{ars(p.costo_mo)}</td>
                  <td className={tarde ? 'rojo small' : 'muted small'}>{fechaHora(data.cargado[p.parte_id])}{tarde && ' · tarde'}</td>
                  <td><Estado v={p.estado} /></td>
                  <td><Link to={`/partes/${p.parte_id}/imprimir`}>PDF</Link></td>
                </tr>
              )
            })}
          </tbody>
        </table>
        <p className="muted nota">“Tarde” = cargado después de las 12 h del día siguiente (objetivo NF-02).</p>
      </Seccion>
    </>
  )
}
