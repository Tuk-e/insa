import { useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { QRCodeSVG } from 'qrcode.react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ESTADOS_PIEZA, et, fecha, n0 } from '../lib/format'
import { Cargando, Estado, Seccion } from '../components/ui'

export const urlPieza = (codigo: string) => `${location.origin}${location.pathname}#/pieza/${encodeURIComponent(codigo)}`

export default function Piezas() {
  const [params, setParams] = useSearchParams()
  const obra = params.get('obra') ?? ''
  const [estado, setEstado] = useState('')
  const [etiquetas, setEtiquetas] = useState(false)
  const { data, error } = useCarga(async () => {
    const obras = ok(await sb.from('obras').select('id,codigo,nombre').order('codigo')) as any[]
    const obraId = obra || obras[0]?.id
    let q = sb.from('piezas').select('*').eq('obra_id', obraId).order('marca').order('nro')
    if (estado) q = q.eq('estado', estado)
    const piezas = ok(await q) as any[]
    return { obras, piezas, obraId: String(obraId) }
  }, [obra, estado])
  if (!data) return <Cargando error={error} />
  const cuenta = (e: string) => data.piezas.filter((p) => p.estado === e).length

  if (etiquetas)
    return (
      <>
        <div className="no-print barra-acciones">
          <button onClick={() => window.print()}>Imprimir etiquetas</button> <button className="link" onClick={() => setEtiquetas(false)}>Volver</button>
        </div>
        <div className="etiquetas">
          {data.piezas.map((p) => (
            <div className="etiqueta" key={p.id}>
              <QRCodeSVG value={urlPieza(p.codigo)} size={96} />
              <div>
                <div className="etq-cod">{p.codigo}</div>
                <div>{p.descripcion}</div>
                <div className="small">{p.perfil} · {n0(p.kg_reales ?? p.kg_teoricos)} kg</div>
                <div className="small">INSA</div>
              </div>
            </div>
          ))}
        </div>
      </>
    )

  return (
    <>
      <h1>Piezas y etiquetas QR</h1>
      <p className="muted">Cada pieza se identifica como <strong>OBRA-MARCA-NN</strong> (por ejemplo BER-C3-02: obra Berisso, marca C3 del plano, unidad 2). La etiqueta QR abre la ficha de la pieza; desde ahí se marca el avance con foto.</p>
      <Seccion
        titulo="Piezas"
        acciones={
          <>
            <select value={data.obraId} onChange={(e) => setParams({ obra: e.target.value })}>{data.obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select>
            <select value={estado} onChange={(e) => setEstado(e.target.value)}><option value="">Todos los estados</option>{ESTADOS_PIEZA.map((e) => <option key={e} value={e}>{et(e)}</option>)}</select>
            <button className="sec" onClick={() => setEtiquetas(true)} disabled={!data.piezas.length}>Etiquetas QR ({data.piezas.length})</button>
          </>
        }
      >
        <div className="ciclo">
          {ESTADOS_PIEZA.map((e) => <div key={e} className={`paso c-${e}`}><strong>{cuenta(e)}</strong><span>{et(e)}</span></div>)}
        </div>
        <table>
          <thead><tr><th>Código</th><th>Descripción</th><th>Perfil</th><th className="num">Kg teóricos</th><th className="num">Kg reales</th><th>Estado</th><th>Montada</th></tr></thead>
          <tbody>
            {data.piezas.map((p) => (
              <tr key={p.id}>
                <td><Link to={`/pieza/${encodeURIComponent(p.codigo)}`}>{p.codigo}</Link></td>
                <td>{p.descripcion}</td>
                <td>{p.perfil ?? '—'}</td>
                <td className="num">{n0(p.kg_teoricos)}</td>
                <td className="num">{n0(p.kg_reales)}</td>
                <td><Estado v={p.estado} /></td>
                <td>{fecha(p.fecha_montaje)}</td>
              </tr>
            ))}
          </tbody>
        </table>
        {data.piezas.length === 0 && <p className="muted">Sin piezas. En la fase siguiente se generan solas desde el listado de piezas del plano (BOM).</p>}
      </Seccion>
    </>
  )
}
