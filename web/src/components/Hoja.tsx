import type { ReactNode } from 'react'
import { useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { fecha } from '../lib/format'

export type Firma = { rol: string; nombre?: string | null; nota?: string }

/** Hoja imprimible común a todos los comprobantes: encabezado de INSA, número, fecha, datos, detalle y firmas */
export function Hoja({ titulo, numero, fechaDoc, leyenda, aviso, datos, children, firmas, pie }: {
  titulo: string; numero: string | number; fechaDoc: string; leyenda?: string; aviso?: ReactNode
  datos: [string, ReactNode][]; children?: ReactNode; firmas: Firma[]; pie?: ReactNode
}) {
  const nav = useNavigate()
  const { data: emp } = useCarga(async () => ok(await sb.from('empresa').select('*').single()) as any)
  return (
    <div className="hoja">
      <div className="no-print barra-acciones">
        <button onClick={() => window.print()}>Imprimir / guardar PDF</button>
        <button className="link" onClick={() => nav(-1)}>Volver</button>
        <span className="muted small">En la ventana de impresión elegí “Guardar como PDF” para tener el archivo.</span>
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
