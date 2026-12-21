import { Link } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import StockNav from '../components/StockNav'
import { fecha, n0 } from '../lib/format'
import { Cargando, Estado, Seccion } from '../components/ui'

export default function Remitos() {
  const { data, error, recargar } = useCarga(async () => {
    const [rs, dest] = await Promise.all([
      sb.from('v_remitos').select('*').order('numero', { ascending: false }).then(ok),
      sb.from('remitos').select('id,destinatario').then(ok),
    ])
    // destinatario no está en la vista: se completa desde la tabla
    const d = Object.fromEntries((dest as any[]).map((x) => [x.id, x.destinatario]))
    return (rs as any[]).map((r) => ({ ...r, destinatario: d[r.id] }))
  })
  if (!data) return <Cargando error={error} />

  const cargarDato = async (r: any, campo: 'nro_remito_legal' | 'nro_cot') => {
    const v = prompt(campo === 'nro_cot' ? 'Número de COT' : 'Número del remito legal (ARCA)', r[campo] ?? '')
    if (v === null) return
    ok(await sb.from('remitos').update({ [campo]: v || null }).eq('id', r.id))
    recargar()
  }
  const recibir = async (r: any) => {
    const quien = prompt('¿Quién recibió en obra?')
    if (!quien) return
    ok(await sb.from('remitos').update({ estado: 'recibido', recibido_por: quien, fecha_recepcion: new Date().toLocaleDateString('en-CA') }).eq('id', r.id))
    recargar()
  }

  return (
    <>
      <h1>Stock</h1>
      <StockNav />
      <Seccion titulo="Remitos internos" acciones={<Link className="boton" to="/remitos/nuevo">Nueva entrega / remito</Link>}>
        <table>
          <thead><tr><th>N°</th><th>Fecha</th><th>Obra</th><th>Orden</th><th className="num">Ítems</th><th className="num">Kg</th><th>Guía</th><th>Remito legal</th><th>COT</th><th>Estado</th><th></th></tr></thead>
          <tbody>
            {data.map((r) => (
              <tr key={r.id}>
                <td>{String(r.numero).padStart(6, '0')}</td>
                <td>{fecha(r.fecha)}</td>
                <td>{r.obra_codigo}{r.destinatario && <div className="muted small">a {r.destinatario}</div>}</td>
                <td>{r.orden_numero ?? '—'}</td>
                <td className="num">{r.items}</td>
                <td className="num">{n0(r.kg_total)}</td>
                <td>{r.guia_numero ? `N° ${r.guia_numero}` : '—'}</td>
                <td className={r.falta_legal ? 'falta' : ''}>
                  <button className="link" onClick={() => cargarDato(r, 'nro_remito_legal')}>{r.nro_remito_legal ?? (r.falta_legal ? 'FALTA · cargar' : 'cargar')}</button>
                </td>
                <td className={r.falta_cot ? 'falta' : ''}>
                  {r.requiere_cot ? <button className="link" onClick={() => cargarDato(r, 'nro_cot')}>{r.nro_cot ?? (r.falta_cot ? 'FALTA · cargar' : 'cargar')}</button> : <span className="muted">no requiere</span>}
                </td>
                <td><Estado v={r.estado} />{r.recibido_por && <div className="muted small">{r.recibido_por}</div>}</td>
                <td className="nowrap">
                  <Link to={`/remitos/${r.id}/imprimir`}>Imprimir</Link>
                  {r.estado === 'en_viaje' && <> · <button className="link" onClick={() => recibir(r)}>Recibido</button></>}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">El sistema emite el remito interno con el detalle de piezas. El remito legal (ARCA) y el COT (ARBA u organismo provincial) se siguen haciendo a mano en las páginas oficiales y su número se carga acá: si el viaje sale sin ellos, queda la alerta en rojo.</p>
      </Seccion>
    </>
  )
}
