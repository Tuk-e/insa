import { Link, useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { fecha, n0, n2 } from '../lib/format'
import { Cargando } from '../components/ui'

export default function RemitoImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const [r, items, emp, obra] = await Promise.all([
      sb.from('v_remitos').select('*').eq('id', id).single().then(ok),
      sb.from('remito_items').select('*').eq('remito_id', id).order('id').then(ok),
      sb.from('empresa').select('*').single().then(ok),
      sb.from('remitos').select('obras(nombre, localidad, provincia, clientes(razon_social))').eq('id', id).single().then(ok),
    ])
    return { r, items, emp, obra } as Record<string, any>
  }, [id])
  if (!data) return <Cargando error={error} />
  const { r, items, emp, obra } = data
  const kg = items.reduce((s: number, i: any) => s + Number(i.kg), 0)

  return (
    <div className="hoja">
      <div className="no-print barra-acciones">
        <button onClick={() => window.print()}>Imprimir / guardar PDF</button> <Link to="/remitos">Volver</Link>
      </div>
      <header className="hoja-head">
        <div>
          <h2>{emp.razon_social}</h2>
          <div>CUIT {emp.cuit}</div>
          <div>{emp.domicilio} · {emp.localidad}</div>
        </div>
        <div className="hoja-num">
          <div className="x">REMITO INTERNO</div>
          <div>N° {String(r.numero).padStart(6, '0')}</div>
          <div>Fecha {fecha(r.fecha)}</div>
          <div className="small">Documento no válido como remito fiscal</div>
        </div>
      </header>
      <table className="hoja-datos">
        <tbody>
          <tr><td>Obra</td><td>{r.obra_codigo} · {obra.obras.nombre} ({obra.obras.localidad}, {obra.obras.provincia})</td></tr>
          <tr><td>Cliente</td><td>{obra.obras.clientes.razon_social}</td></tr>
          {r.destinatario && <tr><td>Entregado a</td><td>{r.destinatario}</td></tr>}
          <tr><td>Origen</td><td>{r.origen}</td></tr>
          <tr><td>Orden</td><td>{r.orden_numero ?? '—'}</td></tr>
          <tr><td>Remito legal</td><td>{r.nro_remito_legal ?? '________________'}</td></tr>
          <tr><td>COT</td><td>{r.requiere_cot ? (r.nro_cot ?? '________________') : 'No requiere'}</td></tr>
          <tr><td>Guía de transporte</td><td>{r.guia_numero ? `N° ${r.guia_numero}` : '—'}</td></tr>
        </tbody>
      </table>
      <table>
        <thead><tr><th>Marca / código</th><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Kg</th></tr></thead>
        <tbody>
          {items.map((i: any) => <tr key={i.id}><td>{i.marca}</td><td>{i.descripcion}</td><td className="num">{n2(i.cantidad)}</td><td>{i.unidad}</td><td className="num">{n0(i.kg)}</td></tr>)}
          <tr className="total"><td colSpan={4}>Total</td><td className="num">{n0(kg)}</td></tr>
        </tbody>
      </table>
      {r.observaciones && <p>Observaciones: {r.observaciones}</p>}
      <div className="firmas">
        <div>Despachó</div>
        <div>Transportista</div>
        <div>Recibió en obra (firma, aclaración y fecha)<br /><span className="small">Indicar faltantes o daños</span></div>
      </div>
    </div>
  )
}
