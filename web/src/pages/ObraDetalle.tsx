import { useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, CAUSAS, ESTADOS_ORDEN, et, exportarCSV, fecha, hoy, n0, n1, n2, pct, RUBROS, usd } from '../lib/format'
import { Aviso, Barra, Cargando, Estado, Kpi, Seccion, Semaforo } from '../components/ui'
import { CampoFoto } from '../components/Foto'
import { subirFoto } from '../lib/fotos'
import { EditarObra, EditarPresupuesto, NuevaEtapa } from './ObraEdicion'

export default function ObraDetalle() {
  const { id } = useParams()
  const obraId = Number(id)
  const [moneda, setMoneda] = useState<'USD' | 'ARS'>('USD')
  const [nuevoCosto, setNuevoCosto] = useState(false)
  const [editando, setEditando] = useState(false)
  const [editPres, setEditPres] = useState(false)
  const { data, error, recargar } = useCarga(async () => {
    const q = (t: string) => sb.from(t).select('*').eq('obra_id', obraId)
    const [obra, rubros, etapas, ordenes, perdidas, costos, piezas] = await Promise.all([
      sb.from('v_estado_obras').select('*').eq('id', obraId).single().then(ok),
      q('v_obra_rubros').then(ok),
      q('obra_etapas').order('orden').then(ok),
      q('ordenes').order('numero').then(ok),
      q('v_perdidas').then(ok),
      q('v_costos_reales').order('fecha', { ascending: false }).then(ok),
      q('v_piezas_obra').maybeSingle().then(ok),
    ])
    return { obra, rubros, etapas, ordenes, perdidas, costos, piezas } as Record<string, any>
  }, [obraId])
  if (!data) return <Cargando error={error} />
  const { obra: o, rubros, etapas, ordenes, perdidas, costos, piezas } = data

  const m = moneda === 'USD' ? usd : ars
  const kP = moneda === 'USD' ? 'presupuesto_usd' : 'presupuesto_ars'
  const kR = moneda === 'USD' ? 'real_usd' : 'real_ars'
  const filas = RUBROS.map((r) => rubros.find((x: any) => x.rubro === r)).filter(Boolean)
  const tot = (k: string) => filas.reduce((s: number, x: any) => s + Number(x[k]), 0)

  // Días perdidos agrupados por causa y responsable
  const porCausa: Record<string, { hh: number; costo: number; cliente: number }> = {}
  perdidas.forEach((p: any) => {
    const c = (porCausa[p.causa] ??= { hh: 0, costo: 0, cliente: 0 })
    c.hh += Number(p.horas_hombre)
    c.costo += Number(p.costo_ars)
    if (p.responsable === 'cliente') c.cliente += Number(p.horas_hombre)
  })

  const cambiarAvance = async (etapa: any, v: string) => {
    ok(await sb.from('obra_etapas').update({ avance_real: Number(v) }).eq('id', etapa.id))
    recargar()
  }
  const cambiarEstadoOrden = async (orden: any, estado: string) => {
    let motivo_bloqueo = orden.motivo_bloqueo
    if (estado === 'bloqueado') {
      motivo_bloqueo = prompt('Motivo del bloqueo')
      if (!motivo_bloqueo) return
    }
    try {
      ok(await sb.from('ordenes').update({ estado, motivo_bloqueo: estado === 'bloqueado' ? motivo_bloqueo : null }).eq('id', orden.id))
    } catch (e) {
      alert((e as Error).message)
    }
    recargar()
  }

  return (
    <>
      <div className="titulo-obra">
        <div>
          <div className="codigo">{o.codigo}</div>
          <h1>{o.nombre}</h1>
          <div className="muted">{o.cliente} · {o.localidad}, {o.provincia} · {fecha(o.fecha_inicio)} al {fecha(o.fecha_fin_prevista)}</div>
        </div>
        <div className="acciones"><Estado v={o.estado} /><button className="sec" onClick={() => setEditando(!editando)}>{editando ? 'Cerrar' : 'Editar obra'}</button></div>
      </div>
      {editando && <EditarObra obraId={obraId} onListo={() => { setEditando(false); recargar() }} />}

      <div className="kpis">
        <Kpi label="Costo" valor={<><Semaforo color={o.semaforo_costo} /> CPI {o.cpi ? n2(o.cpi) : '—'}</>} sub="valor ganado / costo real" />
        <Kpi label="Plazo" valor={<><Semaforo color={o.semaforo_plazo} /> SPI {o.spi ? n2(o.spi) : '—'}</>} sub={`avance ${pct(o.avance_real)} vs plan ${pct(o.avance_plan)}`} />
        <Kpi label="Margen proyectado" valor={usd(o.margen_proyectado_usd)} sub={`sobre contrato ${usd(o.contrato_usd)}`} tono={Number(o.margen_proyectado_usd) < 0 ? 'rojo' : undefined} />
        <Kpi label="Costo por kg montado" valor={o.costo_usd_por_kg_montado ? `US$ ${n2(o.costo_usd_por_kg_montado)}` : '—'} sub={`${n0(o.kg_montados)} kg montados`} />
        <Kpi label="Productividad montaje" valor={o.kg_por_hh ? `${n1(o.kg_por_hh)} kg/HH` : '—'} sub={`${n0(o.hh_trabajadas)} HH trabajadas`} />
        <Kpi label="Horas improductivas" valor={pct(o.pct_improductivo)} sub={`${n0(o.hh_perdidas)} HH · ${n0(o.hh_perdidas_cliente)} por cliente`} tono={Number(o.pct_improductivo) > 15 ? 'amarillo' : undefined} />
        <Kpi label="Piezas montadas" valor={`${o.piezas_montadas} de ${o.piezas}`} sub={`${o.piezas_en_obra_sin_montar} en obra sin montar`} />
        <Kpi label="Carga de partes" valor={`${o.partes_tarde} tarde`} sub={`de ${o.partes_cargados} · último ${fecha(o.ultimo_parte)}`} />
      </div>

      <Seccion
        titulo="Presupuesto contra real por rubro"
        acciones={
          <>
            <button className="sec" onClick={() => setEditPres(!editPres)}>{editPres ? 'Cerrar' : 'Editar presupuesto'}</button>
            <button className={moneda === 'USD' ? '' : 'sec'} onClick={() => setMoneda('USD')}>USD</button>
            <button className={moneda === 'ARS' ? '' : 'sec'} onClick={() => setMoneda('ARS')}>ARS</button>
          </>
        }
      >
        {editPres && <EditarPresupuesto obraId={obraId} onListo={recargar} />}
        <table>
          <thead><tr><th>Rubro</th><th className="num">Presupuesto</th><th className="num">Real</th><th className="num">Desvío</th><th className="num">% consumido</th><th></th></tr></thead>
          <tbody>
            {filas.map((x: any) => {
              const p = Number(x[kP]), r = Number(x[kR])
              const c = p ? (100 * r) / p : null
              return (
                <tr key={x.rubro}>
                  <td>{et(x.rubro)}</td>
                  <td className="num">{m(p)}</td>
                  <td className="num">{m(r)}</td>
                  <td className={`num ${r > p ? 'rojo' : ''}`}>{m(r - p)}</td>
                  <td className="num">{c === null ? (r > 0 ? 'sin presupuesto' : '—') : pct(c)}</td>
                  <td style={{ width: 160 }}>{c !== null && <Barra real={c} plan={Number(o.avance_real)} />}</td>
                </tr>
              )
            })}
            <tr className="total"><td>Total</td><td className="num">{m(tot(kP))}</td><td className="num">{m(tot(kR))}</td><td className="num">{m(tot(kR) - tot(kP))}</td><td className="num">{pct((100 * tot(kR)) / (tot(kP) || 1))}</td><td></td></tr>
          </tbody>
        </table>
        <p className="muted nota">La marca vertical de cada barra es el avance físico de la obra: un rubro que consumió más presupuesto que el avance va camino a pasarse.</p>
      </Seccion>

      <div className="dos-col">
        <Seccion titulo="Plan y avance por etapa">
          <table>
            <thead><tr><th>Etapa</th><th className="num">Peso</th><th>Plan</th><th>Avance real</th></tr></thead>
            <tbody>
              {etapas.map((e: any) => (
                <tr key={e.id}>
                  <td>{e.etapa}</td>
                  <td className="num">{n0(e.peso)} %</td>
                  <td className="muted">{fecha(e.fecha_inicio_plan)} – {fecha(e.fecha_fin_plan)}</td>
                  <td>
                    <input className="corto" type="number" min={0} max={100} defaultValue={e.avance_real} onBlur={(ev) => ev.target.value !== String(e.avance_real) && cambiarAvance(e, ev.target.value)} /> %
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          <NuevaEtapa obraId={obraId} siguiente={etapas.length + 1} onListo={recargar} />
        </Seccion>

        <Seccion titulo="Días perdidos por causa">
          {perdidas.length === 0 ? <p className="muted">Sin horas improductivas registradas.</p> : (
            <table>
              <thead><tr><th>Causa</th><th className="num">HH</th><th className="num">Costo</th><th className="num">Imputables al cliente</th></tr></thead>
              <tbody>
                {CAUSAS.filter((c) => porCausa[c]).map((c) => (
                  <tr key={c}><td>{et(c)}</td><td className="num">{n0(porCausa[c].hh)}</td><td className="num">{ars(porCausa[c].costo)}</td><td className="num">{porCausa[c].cliente ? n0(porCausa[c].cliente) + ' HH' : '—'}</td></tr>
                ))}
              </tbody>
            </table>
          )}
          {perdidas.some((p: any) => p.responsable === 'cliente') && (
            <Aviso tipo="alerta">
              Hay horas perdidas por causas del cliente: sirven de respaldo para pedir ampliación de plazo o un adicional.{' '}
              <button className="link" onClick={() => exportarCSV(`perdidas-cliente-${o.codigo}`, perdidas.filter((p: any) => p.responsable === 'cliente'))}>Exportar respaldo</button>
            </Aviso>
          )}
        </Seccion>
      </div>

      <Seccion titulo="Órdenes (estados de la planilla de INSA)">
        <table>
          <thead><tr><th>N°</th><th>Descripción</th><th>Área</th><th className="num">Kg</th><th>Compromiso</th><th>Estado</th></tr></thead>
          <tbody>
            {ordenes.map((x: any) => (
              <tr key={x.id}>
                <td>{x.numero}</td>
                <td>{x.descripcion}{x.estado === 'bloqueado' && <div className="rojo small">{x.motivo_bloqueo}</div>}</td>
                <td>{et(x.area)}</td>
                <td className="num">{n0(x.kg_estimados)}</td>
                <td>{fecha(x.fecha_compromiso)}</td>
                <td>
                  <select className={`c-${x.estado}`} value={x.estado} onChange={(e) => cambiarEstadoOrden(x, e.target.value)}>
                    {ESTADOS_ORDEN.map((s) => <option key={s} value={s}>{et(s)}</option>)}
                  </select>
                </td>
              </tr>
            ))}
          </tbody>
        </table>
        <NuevaOrden obraId={obraId} codigo={o.codigo} onListo={recargar} />
      </Seccion>

      <Seccion titulo="Piezas identificadas" acciones={<Link to={`/piezas?obra=${obraId}`}>Ver piezas y etiquetas QR</Link>}>
        {piezas ? (
          <p>{piezas.piezas} piezas · {piezas.montadas} montadas ({n0(piezas.kg_montados)} kg de {n0(piezas.kg_total)}) · {piezas.en_obra_sin_montar} en obra pendientes de montaje · {piezas.en_planta} en planta</p>
        ) : <p className="muted">Todavía no hay piezas cargadas para esta obra.</p>}
      </Seccion>

      <Seccion
        titulo="Costos imputados"
        acciones={
          <>
            <button onClick={() => setNuevoCosto(!nuevoCosto)}>{nuevoCosto ? 'Cancelar' : 'Cargar costo'}</button>
            <button className="sec" onClick={() => exportarCSV(`costos-${o.codigo}`, costos)}>Exportar</button>
          </>
        }
      >
        {nuevoCosto && <NuevoCosto obraId={obraId} onListo={() => { setNuevoCosto(false); recargar() }} />}
        <table>
          <thead><tr><th>Fecha</th><th>Rubro</th><th>Origen</th><th>Descripción</th><th className="num">ARS</th><th className="num">USD</th></tr></thead>
          <tbody>
            {costos.slice(0, 60).map((c: any, i: number) => (
              <tr key={i}><td>{fecha(c.fecha)}</td><td>{et(c.rubro)}</td><td className="muted">{c.origen}</td><td>{c.descripcion}</td><td className="num">{ars(c.monto_ars)}</td><td className="num">{usd(c.monto_usd)}</td></tr>
            ))}
          </tbody>
        </table>
        {costos.length > 60 && <p className="muted">Se muestran los 60 más recientes de {costos.length}. Exportá para ver todos.</p>}
      </Seccion>
    </>
  )
}

function NuevoCosto({ obraId, onListo }: { obraId: number; onListo: () => void }) {
  const [f, setF] = useState<any>({ obra_id: obraId, fecha: hoy(), rubro: 'otros', moneda: 'ARS' })
  const [err, setErr] = useState<string | null>(null)
  const [foto, setFoto] = useState<File | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    try {
      const ruta = foto ? await subirFoto(foto, 'costos') : null
      ok(await sb.from('costos_obra').insert({ ...f, foto: ruta }))
      onListo()
    } catch (e) { setErr((e as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Fecha<input type="date" value={f.fecha} onChange={set('fecha')} required /></label>
      <label>Rubro<select value={f.rubro} onChange={set('rubro')}>{RUBROS.filter((r) => r !== 'improductivo').map((r) => <option key={r} value={r}>{et(r)}</option>)}</select></label>
      <label className="span2">Descripción<input onChange={set('descripcion')} required placeholder="Alquiler de grúa, ensayo, compra directa…" /></label>
      <label>Proveedor<input onChange={set('proveedor')} /></label>
      <label>N° de comprobante<input onChange={set('comprobante')} placeholder="FC A 0001-00001234" /></label>
      <CampoFoto onChange={setFoto} />
      <label>Moneda<select value={f.moneda} onChange={set('moneda')}><option>ARS</option><option>USD</option></select></label>
      <label>Monto<input type="number" step="0.01" min="0.01" onChange={set('monto')} required /></label>
      {f.moneda === 'USD' && <label>Tipo de cambio<input type="number" step="0.01" onChange={set('tc')} placeholder="vacío = el del día" /></label>}
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar costo</button></div>
    </form>
  )
}

function NuevaOrden({ obraId, codigo, onListo }: { obraId: number; codigo: string; onListo: () => void }) {
  const [abierta, setAbierta] = useState(false)
  const [f, setF] = useState<any>({ area: 'taller' })
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  if (!abierta) return <button className="sec" onClick={() => setAbierta(true)}>Nueva orden</button>
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    const { count } = await sb.from('ordenes').select('id', { count: 'exact', head: true })
    try {
      ok(await sb.from('ordenes').insert({ ...f, obra_id: obraId, numero: `OT-${String((count ?? 0) + 1).padStart(4, '0')}` }))
      setAbierta(false)
      onListo()
    } catch (e) { alert((e as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label className="span2">Descripción<input required onChange={set('descripcion')} placeholder={`Piezas de ${codigo}…`} /></label>
      <label>Área<select value={f.area} onChange={set('area')}>{['tecnica', 'taller', 'montaje', 'coordinacion'].map((a) => <option key={a} value={a}>{et(a)}</option>)}</select></label>
      <label>Kg estimados<input type="number" onChange={set('kg_estimados')} /></label>
      <label>Compromiso<input type="date" onChange={set('fecha_compromiso')} /></label>
      <div className="span"><button type="submit">Crear orden</button> <button type="button" className="sec" onClick={() => setAbierta(false)}>Cancelar</button></div>
    </form>
  )
}
