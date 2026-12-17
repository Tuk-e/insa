import { Link } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, fecha, n0, n1, n2, pct, usd } from '../lib/format'
import { Aviso, Barra, Cargando, Estado, Kpi, Semaforo } from '../components/ui'

export default function Tablero() {
  const { data, error } = useCarga(async () => {
    const [obras, cajas, remitos, convenio] = await Promise.all([
      sb.from('v_estado_obras').select('*').order('codigo').then(ok),
      sb.from('v_cajas').select('*').then(ok),
      sb.from('v_remitos').select('id,numero,obra_codigo,falta_legal,falta_cot').or('falta_legal.eq.true,falta_cot.eq.true').then(ok),
      sb.from('v_alertas_convenio').select('*').then(ok),
    ])
    return { obras, cajas, remitos, convenio }
  })
  if (!data) return <Cargando error={error} />
  const { obras, cajas, remitos, convenio } = data as { obras: any[]; cajas: any[]; remitos: any[]; convenio: any[] }

  const activas = obras.filter((o) => ['adjudicada', 'en_curso'].includes(o.estado))
  const contrato = activas.reduce((s, o) => s + Number(o.contrato_usd ?? 0), 0)
  const margen = activas.reduce((s, o) => s + Number(o.margen_proyectado_usd ?? 0), 0)
  const aReponer = cajas.reduce((s, c) => s + Number(c.a_reponer), 0)
  const pendientes = cajas.reduce((s, c) => s + Number(c.cant_pendientes), 0)
  const hoy = new Date().toLocaleDateString('en-CA')

  return (
    <>
      <h1>Tablero de obras</h1>
      <div className="kpis">
        <Kpi label="Obras activas" valor={activas.length} />
        <Kpi label="Contratos activos" valor={usd(contrato)} />
        <Kpi label="Margen proyectado" valor={usd(margen)} sub={pct((100 * margen) / (contrato || 1))} tono={margen < 0 ? 'rojo' : undefined} />
        <Kpi label="Caja chica a reponer" valor={ars(aReponer)} sub={`${pendientes} gastos por aprobar`} />
      </div>

      <div className="grid-obras">
        {obras.map((o) => (
          <Link to={`/obras/${o.id}`} key={o.id} className="card-obra">
            <div className="card-head">
              <div>
                <div className="codigo">{o.codigo}</div>
                <div className="titulo">{o.nombre}</div>
                <div className="muted">
                  {o.cliente} · {o.localidad}
                </div>
              </div>
              <Estado v={o.estado} />
            </div>
            <div className="semaforos">
              <span>
                <Semaforo color={o.semaforo_costo} /> Costo {o.cpi ? `CPI ${n2(o.cpi)}` : 'sin datos'}
              </span>
              <span>
                <Semaforo color={o.semaforo_plazo} /> Plazo {o.spi ? `SPI ${n2(o.spi)}` : 'sin datos'}
              </span>
            </div>
            <div className="avance-label">
              Avance {pct(o.avance_real)} <span className="muted">· plan {pct(o.avance_plan)}</span>
            </div>
            <Barra real={Number(o.avance_real)} plan={Number(o.avance_plan)} />
            <table className="mini">
              <tbody>
                <tr><td>Contrato</td><td>{usd(o.contrato_usd)}</td></tr>
                <tr><td>Costo real / presupuesto</td><td>{usd(o.real_usd)} / {usd(o.presupuesto_usd)}</td></tr>
                <tr><td>Margen proyectado</td><td className={Number(o.margen_proyectado_usd) < 0 ? 'rojo' : ''}>{usd(o.margen_proyectado_usd)}</td></tr>
                <tr><td>Kg montados</td><td>{n0(o.kg_montados)} de {n0(o.kg_previstos)}</td></tr>
                <tr><td>Horas improductivas</td><td>{pct(o.pct_improductivo)} {Number(o.hh_perdidas_cliente) > 0 && <span className="muted">({n1(o.hh_perdidas_cliente)} HH por cliente)</span>}</td></tr>
                <tr><td>Último parte</td><td>{fecha(o.ultimo_parte)}</td></tr>
              </tbody>
            </table>
            <div className="badges">
              {o.remitos_sin_doc > 0 && <span className="badge b-rojo">{o.remitos_sin_doc} remito(s) sin remito legal o COT</span>}
              {o.partes_abiertos > 0 && <span className="badge b-amarillo">{o.partes_abiertos} parte(s) sin cerrar</span>}
              {o.partes_tarde > 0 && <span className="badge">{o.partes_tarde} parte(s) cargados tarde</span>}
              {o.estado === 'en_curso' && o.ultimo_parte && o.ultimo_parte < hoy && o.dias_desde_ultimo_parte > 3 && (
                <span className="badge b-rojo">{o.dias_desde_ultimo_parte} días sin parte</span>
              )}
            </div>
          </Link>
        ))}
      </div>

      <h2>Alertas</h2>
      {remitos.length === 0 && convenio.length === 0 && pendientes === 0 && <Aviso tipo="ok">Sin alertas.</Aviso>}
      {remitos.map((r) => (
        <Aviso tipo="error" key={r.id}>
          Remito N° {r.numero} ({r.obra_codigo}) salió sin {[r.falta_legal && 'número de remito legal', r.falta_cot && 'COT'].filter(Boolean).join(' ni ')}.{' '}
          <Link to="/remitos">Cargarlo</Link>
        </Aviso>
      ))}
      {convenio.map((c, i) => (
        <Aviso tipo="alerta" key={i}>
          {c.nombre} ({c.legajo}, {c.convenio}) figura en el parte de montaje de {c.obra_codigo} del {fecha(c.fecha)}. Un cambio de tareas puede
          cambiar su encuadre: revisarlo con el asesor laboral.
        </Aviso>
      ))}
      {pendientes > 0 && (
        <Aviso>
          Hay {pendientes} gastos de caja chica esperando aprobación. <Link to="/caja">Revisarlos</Link>
        </Aviso>
      )}
      <p className="muted nota">
        CPI = valor ganado / costo real (menor a 1: gasta más de lo que avanza). SPI = avance real / avance planificado (menor a 1: atrasada). Semáforo verde ≥ 0,95,
        amarillo 0,85–0,95, rojo &lt; 0,85. Los montos se comparan en dólares al tipo de cambio de cada fecha, porque en pesos históricos la inflación distorsiona la comparación con contratos en USD.
      </p>
    </>
  )
}
