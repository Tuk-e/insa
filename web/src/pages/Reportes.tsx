import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, CAUSAS, et, exportarCSV, n0, n1, n2, pct, usd } from '../lib/format'
import { Aviso, Cargando, Seccion, Semaforo } from '../components/ui'

type Tab = 'jornales' | 'obras' | 'perdidas'

export default function Reportes() {
  const [tab, setTab] = useState<Tab>('jornales')
  return (
    <>
      <h1>Reportes</h1>
      <div className="tabs">
        <button className={tab === 'jornales' ? '' : 'sec'} onClick={() => setTab('jornales')}>Pre-liquidación de jornales</button>
        <button className={tab === 'obras' ? '' : 'sec'} onClick={() => setTab('obras')}>Estado e indicadores de obras</button>
        <button className={tab === 'perdidas' ? '' : 'sec'} onClick={() => setTab('perdidas')}>Días perdidos</button>
      </div>
      {tab === 'jornales' && <Jornales />}
      {tab === 'obras' && <EstadoObras />}
      {tab === 'perdidas' && <Perdidas />}
    </>
  )
}

function Jornales() {
  const [quincena, setQuincena] = useState<string>('')
  const { data, error } = useCarga(async () => ok(await sb.from('v_preliquidacion').select('*').order('quincena', { ascending: false }).order('convenio').order('legajo')) as any[])
  if (!data) return <Cargando error={error} />
  const quincenas = [...new Set(data.map((r) => r.quincena))]
  const q = quincena || quincenas[0]
  const filas = data.filter((r) => r.quincena === q)
  const abiertos = filas.some((r) => r.incluye_partes_abiertos)
  const sum = (rs: any[], k: string) => rs.reduce((s, r) => s + Number(r[k]), 0)

  return (
    <Seccion
      titulo={`Quincena ${q ?? ''}`}
      acciones={
        <>
          <select value={q} onChange={(e) => setQuincena(e.target.value)}>{quincenas.map((x) => <option key={x}>{x}</option>)}</select>
          <button className="sec" onClick={() => exportarCSV(`preliquidacion-${q}`, filas)}>Exportar para el estudio</button>
        </>
      }
    >
      {abiertos && <Aviso tipo="alerta">Incluye partes sin cerrar: los importes pueden cambiar. Cerrá los partes antes de exportar.</Aviso>}
      {(['UOCRA', 'UOM'] as const).map((conv) => {
        const rs = filas.filter((r) => r.convenio === conv)
        if (!rs.length) return null
        return (
          <div key={conv}>
            <h3>{conv === 'UOCRA' ? 'Montaje · UOCRA (Ley 22.250)' : 'Fabricación · UOM'}</h3>
            <table>
              <thead><tr><th>Legajo</th><th>Empleado</th><th>Categoría</th><th>Obras</th><th className="num">Días</th><th className="num">Hs normales</th><th className="num">Hs extra</th><th className="num">Valor hora</th><th className="num">Bruto</th><th className="num">Cargas est.</th>{conv === 'UOCRA' && <th className="num">Fondo de cese</th>}<th className="num">Costo empresa</th></tr></thead>
              <tbody>
                {rs.map((r) => (
                  <tr key={r.empleado_id}>
                    <td>{r.legajo}</td><td>{r.nombre}</td><td>{r.categoria}</td><td>{r.obras}</td>
                    <td className="num">{r.dias}</td><td className="num">{n1(r.horas_normales)}</td><td className="num">{n1(r.horas_extra)}</td>
                    <td className="num">{ars(r.valor_hora)}</td><td className="num">{ars(r.bruto)}</td><td className="num">{ars(r.cargas_estimadas)}</td>
                    {conv === 'UOCRA' && <td className="num">{ars(r.fondo_cese)}</td>}
                    <td className="num"><strong>{ars(Number(r.bruto) + Number(r.cargas_estimadas) + Number(r.fondo_cese))}</strong></td>
                  </tr>
                ))}
                <tr className="total">
                  <td colSpan={5}>Total {conv}</td><td className="num">{n1(sum(rs, 'horas_normales'))}</td><td className="num">{n1(sum(rs, 'horas_extra'))}</td><td></td>
                  <td className="num">{ars(sum(rs, 'bruto'))}</td><td className="num">{ars(sum(rs, 'cargas_estimadas'))}</td>
                  {conv === 'UOCRA' && <td className="num">{ars(sum(rs, 'fondo_cese'))}</td>}
                  <td className="num">{ars(sum(rs, 'bruto') + sum(rs, 'cargas_estimadas') + sum(rs, 'fondo_cese'))}</td>
                </tr>
              </tbody>
            </table>
          </div>
        )
      })}
      <p className="muted nota">Pre-liquidación operativa, no legal: horas de los partes valorizadas con el valor hora del legajo; extras con el recargo de Configuración. Los recibos, el F.931 y el libro de sueldos los emite el estudio contable. Valores hora de la demo ficticios.</p>
    </Seccion>
  )
}

function EstadoObras() {
  const { data, error } = useCarga(async () => ok(await sb.from('v_estado_obras').select('*').order('codigo')) as any[])
  if (!data) return <Cargando error={error} />
  const filas: [string, (o: any) => React.ReactNode][] = [
    ['Estado', (o) => et(o.estado)],
    ['Costo (CPI)', (o) => <><Semaforo color={o.semaforo_costo} /> {o.cpi ? n2(o.cpi) : '—'}</>],
    ['Plazo (SPI)', (o) => <><Semaforo color={o.semaforo_plazo} /> {o.spi ? n2(o.spi) : '—'}</>],
    ['Avance real / plan', (o) => `${pct(o.avance_real)} / ${pct(o.avance_plan)}`],
    ['Contrato', (o) => usd(o.contrato_usd)],
    ['Costo real', (o) => usd(o.real_usd)],
    ['Costo proyectado al final', (o) => usd(o.costo_proyectado_usd)],
    ['Margen proyectado', (o) => <span className={Number(o.margen_proyectado_usd) < 0 ? 'rojo' : ''}>{usd(o.margen_proyectado_usd)} ({pct((100 * o.margen_proyectado_usd) / (o.contrato_usd || 1))})</span>],
    ['Kg montados', (o) => `${n0(o.kg_montados)} de ${n0(o.kg_previstos)}`],
    ['Costo por kg montado', (o) => (o.costo_usd_por_kg_montado ? `US$ ${n2(o.costo_usd_por_kg_montado)}` : '—')],
    ['Kg montados por HH', (o) => n1(o.kg_por_hh)],
    ['Horas improductivas', (o) => `${pct(o.pct_improductivo)} (${n0(o.hh_perdidas)} HH)`],
    ['HH perdidas por el cliente', (o) => n0(o.hh_perdidas_cliente)],
    ['Partes cargados tarde', (o) => `${o.partes_tarde} de ${o.partes_cargados}`],
    ['Días desde el último parte', (o) => o.dias_desde_ultimo_parte ?? '—'],
    ['Piezas montadas', (o) => `${o.piezas_montadas} de ${o.piezas}`],
    ['Remitos sin remito legal o COT', (o) => <span className={o.remitos_sin_doc ? 'rojo' : ''}>{o.remitos_sin_doc}</span>],
  ]
  return (
    <Seccion titulo="Comparativo de obras" acciones={<button className="sec" onClick={() => exportarCSV('estado-obras', data)}>Exportar</button>}>
      <table>
        <thead><tr><th>Indicador</th>{data.map((o) => <th key={o.id}>{o.codigo} · {o.nombre}</th>)}</tr></thead>
        <tbody>{filas.map(([label, f]) => <tr key={label}><td>{label}</td>{data.map((o) => <td key={o.id}>{f(o)}</td>)}</tr>)}</tbody>
      </table>
      <p className="muted nota">CPI = presupuesto × avance / costo real. SPI = avance real / avance planificado. Costo proyectado = real + presupuesto × (1 − avance). Todo en USD al tipo de cambio de cada fecha.</p>
    </Seccion>
  )
}

function Perdidas() {
  const { data, error } = useCarga(async () => ok(await sb.from('v_perdidas').select('*').order('fecha', { ascending: false })) as any[])
  if (!data) return <Cargando error={error} />
  const obras = [...new Set(data.map((p) => p.obra_codigo))]
  const celda = (obra: string, causa: string) => data.filter((p) => p.obra_codigo === obra && p.causa === causa).reduce((s, p) => s + Number(p.horas_hombre), 0)
  return (
    <>
      <Seccion titulo="Horas-hombre improductivas por causa" acciones={<button className="sec" onClick={() => exportarCSV('dias-perdidos', data)}>Exportar</button>}>
        <table>
          <thead><tr><th>Causa</th>{obras.map((o) => <th key={o} className="num">{o}</th>)}</tr></thead>
          <tbody>{CAUSAS.map((c) => <tr key={c}><td>{et(c)}</td>{obras.map((o) => <td key={o} className="num">{n0(celda(o, c)) === '0' ? '—' : n0(celda(o, c))}</td>)}</tr>)}</tbody>
        </table>
      </Seccion>
      <Seccion titulo="Detalle">
        <table>
          <thead><tr><th>Fecha</th><th>Obra</th><th>Causa</th><th>Responsable</th><th className="num">HH</th><th className="num">Costo</th><th>Detalle</th></tr></thead>
          <tbody>{data.map((p, i) => <tr key={i}><td>{p.fecha.split('-').reverse().join('/')}</td><td>{p.obra_codigo}</td><td>{et(p.causa)}</td><td className={p.responsable === 'cliente' ? 'amarillo' : ''}>{et(p.responsable)}</td><td className="num">{n1(p.horas_hombre)}</td><td className="num">{ars(p.costo_ars)}</td><td>{p.descripcion}</td></tr>)}</tbody>
        </table>
      </Seccion>
    </>
  )
}
