import { useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { QRCodeSVG } from 'qrcode.react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ESTADOS_PIEZA, et, fecha, fechaHora, hoy, n0 } from '../lib/format'
import { Aviso, Cargando, Estado } from '../components/ui'
import { urlPieza } from './Piezas'

export default function PiezaFicha() {
  const { codigo } = useParams()
  const [foto, setFoto] = useState('')
  const { data, error, recargar } = useCarga(async () => {
    const p: any = ok(await sb.from('piezas').select('*, obras(codigo,nombre), ordenes(numero,estado), remitos(numero,fecha)').eq('codigo', codigo).maybeSingle())
    const hist = p ? (ok(await sb.from('pieza_historial').select('*').eq('pieza_id', p.id).order('fecha', { ascending: false })) as any[]) : []
    return { p, hist }
  }, [codigo])
  if (!data) return <Cargando error={error} />
  const { p, hist } = data
  if (!p) return <Aviso tipo="error">No existe la pieza {codigo}.</Aviso>

  const idx = ESTADOS_PIEZA.indexOf(p.estado)
  const siguiente = ESTADOS_PIEZA[idx + 1]
  const avanzar = async () => {
    const cambios: any = { estado: siguiente }
    if (siguiente === 'montada') {
      cambios.fecha_montaje = hoy()
      cambios.foto_montaje = foto || null
    }
    try {
      ok(await sb.from('piezas').update(cambios).eq('id', p.id))
      recargar()
    } catch (e) { alert((e as Error).message) }
  }

  return (
    <div className="ficha">
      <div className="ficha-head">
        <div>
          <div className="codigo">{p.obras.codigo} · {p.obras.nombre}</div>
          <h1>{p.codigo}</h1>
          <div>{p.descripcion} {p.perfil && `· ${p.perfil}`}</div>
        </div>
        <QRCodeSVG value={urlPieza(p.codigo)} size={88} />
      </div>
      <div className="ciclo">
        {ESTADOS_PIEZA.map((e, i) => <div key={e} className={`paso ${i <= idx ? 'hecho' : ''} ${i === idx ? 'actual' : ''}`}><span>{et(e)}</span></div>)}
      </div>
      <table className="mini">
        <tbody>
          <tr><td>Estado</td><td><Estado v={p.estado} /></td></tr>
          <tr><td>Kg teóricos / reales</td><td>{n0(p.kg_teoricos)} / {n0(p.kg_reales)}</td></tr>
          <tr><td>Orden</td><td>{p.ordenes ? `${p.ordenes.numero} (${et(p.ordenes.estado)})` : '—'}</td></tr>
          <tr><td>Remito</td><td>{p.remitos ? `N° ${String(p.remitos.numero).padStart(6, '0')} del ${fecha(p.remitos.fecha)}` : '—'}</td></tr>
          <tr><td>Montada</td><td>{fecha(p.fecha_montaje)}</td></tr>
          {p.foto_montaje && <tr><td>Foto</td><td><a href={p.foto_montaje} target="_blank" rel="noreferrer">Ver foto</a></td></tr>}
        </tbody>
      </table>
      {siguiente && (
        <div className="caja-form">
          {siguiente === 'montada' && <label>Link a la foto del montaje (opcional en la demo)<input value={foto} onChange={(e) => setFoto(e.target.value)} placeholder="https://…" /></label>}
          <button className="grande" onClick={avanzar}>Marcar como {et(siguiente)}</button>
        </div>
      )}
      <h3>Historial</h3>
      <ul className="hist">
        {hist.map((h: any) => <li key={h.id}>{fechaHora(h.fecha)} · {h.estado_anterior ? `${et(h.estado_anterior)} → ` : ''}{et(h.estado_nuevo)}</li>)}
      </ul>
      <Link to={`/piezas?obra=${p.obra_id}`}>Ver todas las piezas de la obra</Link>
    </div>
  )
}
