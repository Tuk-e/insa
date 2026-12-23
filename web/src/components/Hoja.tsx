import { useEffect, useState, type ReactNode } from 'react'
import { useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { fecha, fechaHora } from '../lib/format'

export type TipoDoc = 'parte' | 'caja' | 'vale' | 'remito' | 'guia' | 'oc' | 'recepcion' | 'stock'

export type Firma = { rol: string; nombre?: string | null; nota?: string }

/** Hoja imprimible común a todos los comprobantes: encabezado de INSA, número, fecha, datos, detalle y firmas */
export function Hoja({ doc, titulo, numero, fechaDoc, leyenda, aviso, datos, children, firmas, pie }: {
  doc: { tipo: TipoDoc; id: number }
  titulo: string; numero: string | number; fechaDoc: string; leyenda?: string; aviso?: ReactNode
  datos: [string, ReactNode][]; children?: ReactNode; firmas: Firma[]; pie?: ReactNode
}) {
  const nav = useNavigate()
  const { data: emp } = useCarga(async () => ok(await sb.from('empresa').select('*').single()) as any)
  const ctl = useImpresiones(doc)
  return (
    <div className="hoja">
      <div className="no-print barra-acciones">
        <button onClick={ctl.imprimir} disabled={ctl.imprimiendo}>{ctl.siguiente === 1 ? 'Imprimir ORIGINAL' : `Imprimir DUPLICADO (copia ${ctl.siguiente})`}</button>
        <button className="link" onClick={() => nav(-1)}>Volver</button>
        <span className="muted small">Ver esta hoja no gasta el original: cuenta al apretar Imprimir. Para el archivo, elegí “Guardar como PDF”.</span>
      </div>
      <div className="no-print">
        {ctl.pregunta && (
          <div className="aviso a-alerta pregunta-impresion">
            ¿Salió bien la copia {ctl.pregunta === 1 ? 'ORIGINAL' : `DUPLICADO ${ctl.pregunta}`}?
            <button onClick={ctl.confirmar}>Sí, salió</button>
            <button className="sec" onClick={ctl.anular}>No salió: anular esta impresión</button>
            <span className="small muted">Si no contestás, queda registrada como impresa.</span>
          </div>
        )}
        {ctl.error && <div className="aviso a-error">{ctl.error}</div>}
        <div className="small muted">
          {ctl.hist === null ? '' : ctl.hist.length === 0 ? 'Todavía no se imprimió el original.' : `Original impreso el ${fechaHora(ctl.hist[0].impreso_en)} por ${ctl.hist[0].impreso_por_nombre ?? '—'}${ctl.hist.length > 1 ? ` · ${ctl.hist.length - 1} duplicado(s), el último el ${fechaHora(ctl.hist[ctl.hist.length - 1].impreso_en)}` : ''}`}
        </div>
      </div>
      <div className={`sello solo-print ${ctl.actual === 1 ? 'sello-original' : ctl.actual ? 'sello-duplicado' : 'sello-nc'}`}>
        {ctl.actual === 1 ? 'ORIGINAL' : ctl.actual ? `DUPLICADO · copia ${ctl.actual}` : 'COPIA NO CONTROLADA'}
        {!ctl.actual && <div className="sello-sub">Imprimir desde el botón del sistema</div>}
        {ctl.actual && ctl.actual > 1 && ctl.hist?.[0] && <div className="sello-sub">Original impreso el {fechaHora(ctl.hist[0].impreso_en)}</div>}
      </div>
      {aviso}
      <header className="hoja-head">
        <div>
          <h2>{emp?.razon_social ?? 'INTERNACIONAL NAVES S.A.'}</h2>
          <div>CUIT {emp?.cuit ?? ''}</div>
          <div>{emp?.domicilio ?? ''}{emp?.localidad ? ` · ${emp.localidad}` : ''}</div>
        </div>
        <div className="hoja-num">
          <div className="x">{titulo}</div>
          <div>N° {typeof numero === 'number' ? String(numero).padStart(6, '0') : numero}</div>
          <div>Fecha {fecha(fechaDoc)}</div>
          {leyenda && <div className="small">{leyenda}</div>}
        </div>
      </header>
      <table className="hoja-datos"><tbody>{datos.filter(([, v]) => v !== null && v !== undefined && v !== '').map(([k, v]) => <tr key={k}><td>{k}</td><td>{v}</td></tr>)}</tbody></table>
      {children}
      {pie}
      <div className="firmas" style={{ gridTemplateColumns: `repeat(${firmas.length}, 1fr)` }}>
        {firmas.map((f) => (
          <div key={f.rol} className="firma">
            <div className="firma-linea">Firma</div>
            <div className="firma-linea">Aclaración{f.nombre ? <span className="muted">&nbsp;({f.nombre})</span> : ''}</div>
            <div className="firma-linea">DNI / Fecha</div>
            <div className="firma-rol">{f.rol}</div>
            {f.nota && <div className="small muted">{f.nota}</div>}
          </div>
        ))}
      </div>
      <div className="small muted hoja-pie">Emitido por el sistema de gestión de INSA · {new Date().toLocaleString('es-AR', { hour12: false })}</div>
    </div>
  )
}

/** Control de copias: la primera impresión registrada es ORIGINAL; las siguientes, DUPLICADO */
function useImpresiones(doc: { tipo: TipoDoc; id: number }) {
  const [hist, setHist] = useState<any[] | null>(null)
  const [actual, setActual] = useState<number | null>(null)       // copia que se está imprimiendo
  const [pregunta, setPregunta] = useState<number | null>(null)   // copia a confirmar después del diálogo
  const [imprimiendo, setImprimiendo] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const cargar = async () => {
    const r = await sb.from('v_impresiones').select('*').eq('documento', doc.tipo).eq('documento_id', doc.id).eq('anulada', false).order('copia')
    setHist(r.error ? [] : (r.data as any[]))
  }
  useEffect(() => { if (doc.id) cargar() }, [doc.tipo, doc.id]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    const despues = () => {
      setImprimiendo(false)
      setActual((a) => { if (a) setPregunta(a); return null })  // después del diálogo, un Ctrl+P sale como no controlada
    }
    window.addEventListener('afterprint', despues)
    return () => window.removeEventListener('afterprint', despues)
  }, [])
  const imprimir = async () => {
    setError(null); setPregunta(null); setImprimiendo(true)
    const r = await sb.rpc('registrar_impresion', { p_documento: doc.tipo, p_id: doc.id })
    if (r.error) {
      setError('No se pudo registrar la impresión (' + r.error.message + '). Sale como copia no controlada.')
      setActual(null)
    } else {
      setActual(r.data as number)
      await cargar()
    }
    // se espera a que el sello quede dibujado antes de abrir el diálogo de impresión
    setTimeout(() => window.print(), 80)
  }
  const confirmar = () => setPregunta(null)
  const anular = async () => {
    const r = await sb.rpc('anular_impresion', { p_documento: doc.tipo, p_id: doc.id })
    if (r.error) setError(r.error.message)
    setPregunta(null); setActual(null); await cargar()
  }
  const siguiente = (hist?.length ?? 0) + 1
  return { hist, actual, pregunta, imprimiendo, error, imprimir, confirmar, anular, siguiente }
}
