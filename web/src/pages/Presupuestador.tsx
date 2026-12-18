import { useEffect, useMemo, useState } from 'react'
import {
  calcular, CERRAMIENTOS, ENTRADA_EJEMPLO, LOCALIDADES, PRECIOS_EJEMPLO, SUELOS, SUPUESTOS, TECHOS,
  type Entrada, type Precios,
} from '../lib/presupuestador'
import Esquema from './PresupuestadorEsquema'
import './presupuestador.css'

const nf = (d = 0) => new Intl.NumberFormat('es-AR', { minimumFractionDigits: d, maximumFractionDigits: d })
const f0 = (x: number) => nf(0).format(x)
const f1 = (x: number) => nf(1).format(x)
const f2 = (x: number) => nf(2).format(x)
const usd = (x: number) => 'US$ ' + f0(x)

const EMPRESA = {
  razon: 'INTERNACIONAL NAVES S.A.',
  cuit: '30-71722365-5',
  domicilio: 'Ruta Nacional 14 km 54,5 · Gualeguaychú, Entre Ríos',
}

function usePersistente<T>(clave: string, inicial: T) {
  const [v, setV] = useState<T>(() => {
    try {
      const s = localStorage.getItem(clave)
      return s ? { ...inicial, ...JSON.parse(s) } : inicial
    } catch {
      return inicial
    }
  })
  useEffect(() => localStorage.setItem(clave, JSON.stringify(v)), [clave, v])
  return [v, setV] as const
}

function Num({ label, value, onChange, step = 1, min = 0, sufijo }: { label: string; value: number; onChange: (v: number) => void; step?: number; min?: number; sufijo?: string }) {
  return (
    <label>
      {label}
      <div className="pz-num">
        <input type="number" value={Number.isFinite(value) ? value : ''} step={step} min={min} onChange={(e) => onChange(e.target.value === '' ? NaN : Number(e.target.value))} />
        {sufijo && <span>{sufijo}</span>}
      </div>
    </label>
  )
}

export default function Presupuestador() {
  const [e, setE] = usePersistente<Entrada>('insa.pres.entrada', ENTRADA_EJEMPLO)
  const [p, setP] = usePersistente<Precios>('insa.pres.precios', PRECIOS_EJEMPLO)
  const [verPrecios, setVerPrecios] = useState(false)
  const set = <K extends keyof Entrada>(k: K, v: Entrada[K]) => setE((x) => ({ ...x, [k]: v }))
  const setPr = <K extends keyof Precios>(k: K, v: Precios[K]) => setP((x) => ({ ...x, [k]: v }))

  const loc = LOCALIDADES.find((l) => l.id === e.localidad) ?? LOCALIDADES[0]
  const vSugerida = loc.V[e.categoria - 1]

  function elegirLocalidad(id: string) {
    const l = LOCALIDADES.find((x) => x.id === id)!
    setE((x) => ({ ...x, localidad: id, V: l.V[x.categoria - 1], km: id === 'otra' ? x.km : l.km, costa: !!l.costa }))
  }
  function elegirCategoria(c: 1 | 2 | 3) {
    setE((x) => ({ ...x, categoria: c, V: loc.V[c - 1] }))
  }

  const valido = [e.luz, e.largo, e.altura, e.separacion, e.pendiente, e.V, e.sigma, e.profundidad, e.km].every((x) => Number.isFinite(x) && x >= 0) && e.luz > 0 && e.largo > 0 && e.altura > 0 && e.separacion > 0 && e.sigma > 0
  const r = useMemo(() => (valido ? calcular(e, p) : null), [e, p, valido])
  const [hoy] = useState(() => new Date().toLocaleDateString('es-AR'))

  return (
    <div className="pz">
      <div className="no-print">
        <h1>Presupuestador de galpones · alma llena</h1>
        <div className="aviso a-alerta">
          <strong>Predimensionado para cotizar, no es un cálculo estructural.</strong> Estima kilos y fundaciones con fórmulas simplificadas
          y supuestos listados abajo. Toda obra adjudicada requiere cálculo, planos y firma de un profesional matriculado según CIRSOC 101/102/201-2025 y 301-2018.
        </div>
      </div>

      <div className="pz-grid">
        <div className="no-print">
          <section className="pz-card">
            <h3>Cliente y obra</h3>
            <div className="pz-campos">
              <label>Cliente<input value={e.cliente} onChange={(x) => set('cliente', x.target.value)} placeholder="Razón social" /></label>
              <label>Obra / referencia<input value={e.obra} onChange={(x) => set('obra', x.target.value)} placeholder="Galpón depósito…" /></label>
            </div>
          </section>

          <section className="pz-card">
            <h3>Geometría</h3>
            <div className="pz-campos">
              <Num label="Luz (ancho)" value={e.luz} onChange={(v) => set('luz', v)} sufijo="m" />
              <Num label="Largo" value={e.largo} onChange={(v) => set('largo', v)} sufijo="m" />
              <Num label="Altura al alero" value={e.altura} onChange={(v) => set('altura', v)} step={0.5} sufijo="m" />
              <Num label="Pendiente de techo" value={e.pendiente} onChange={(v) => set('pendiente', v)} sufijo="%" />
              <Num label="Separación de pórticos" value={e.separacion} onChange={(v) => set('separacion', v)} step={0.5} sufijo="m" />
            </div>
          </section>

          <section className="pz-card">
            <h3>Techo y cerramiento</h3>
            <div className="pz-campos">
              <label>Tipo de techo
                <select value={e.techo} onChange={(x) => set('techo', x.target.value as Entrada['techo'])}>
                  {Object.entries(TECHOS).map(([k, t]) => <option key={k} value={k}>{t.nombre}</option>)}
                </select>
              </label>
              <label>Cerramiento lateral
                <select value={e.cerramiento} onChange={(x) => set('cerramiento', x.target.value as Entrada['cerramiento'])}>
                  {Object.entries(CERRAMIENTOS).map(([k, t]) => <option key={k} value={k}>{t.nombre}</option>)}
                </select>
              </label>
              <label className="check"><input type="checkbox" checked={e.cerrarFrentes} disabled={e.cerramiento === 'abierto'} onChange={(x) => set('cerrarFrentes', x.target.checked)} /> Cerrar también los frentes (hastiales)</label>
            </div>
          </section>

          <section className="pz-card">
            <h3>Ubicación y viento (CIRSOC 102-2025)</h3>
            <div className="pz-campos">
              <label>Localidad
                <select value={e.localidad} onChange={(x) => elegirLocalidad(x.target.value)}>
                  {LOCALIDADES.map((l) => <option key={l.id} value={l.id}>{l.nombre}</option>)}
                </select>
              </label>
              <label>Categoría de riesgo
                <select value={e.categoria} onChange={(x) => elegirCategoria(Number(x.target.value) as 1 | 2 | 3)}>
                  <option value={1}>I · depósito o galpón normalmente no ocupado</option>
                  <option value={2}>II · nave industrial, comercio (habitual)</option>
                  <option value={3}>III-IV · reunión masiva, escuela, esencial</option>
                </select>
              </label>
              <Num label="Velocidad básica V adoptada" value={e.V} onChange={(v) => set('V', v)} step={0.1} sufijo="m/s" />
              <label>Exposición
                <select value={e.exposicion} onChange={(x) => set('exposicion', x.target.value as Entrada['exposicion'])}>
                  <option value="B">B · urbano / suburbano, obstáculos cercanos</option>
                  <option value="C">C · campo abierto (habitual en parques industriales)</option>
                  <option value="D">D · frente al mar o río ancho</option>
                </select>
              </label>
              <label className="check"><input type="checkbox" checked={e.costa} onChange={(x) => set('costa', x.target.checked)} /> A menos de 1 km de la costa (hormigón H-35)</label>
            </div>
            <p className="nota muted">
              V sugerida para {loc.nombre}, categoría {['I', 'II', 'III-IV'][e.categoria - 1]}: <strong>{f1(vSugerida)} m/s</strong>{' '}
              {loc.oficial ? '(tabla oficial, Fig. 1.5-1D).' : '(estimada por cercanía: verificar en el mapa del reglamento).'}
            </p>
          </section>

          <section className="pz-card">
            <h3>Suelo y fundaciones (CIRSOC 201-2025)</h3>
            <div className="pz-campos">
              <label>Tipo de suelo
                <select value={SUELOS.find((s) => s.sigma === e.sigma)?.id ?? ''} onChange={(x) => set('sigma', SUELOS.find((s) => s.id === x.target.value)!.sigma)}>
                  {SUELOS.map((s) => <option key={s.id} value={s.id}>{s.nombre}</option>)}
                  {!SUELOS.some((s) => s.sigma === e.sigma) && <option value="">Otro (manual)</option>}
                </select>
              </label>
              <Num label="Tensión admisible" value={e.sigma} onChange={(v) => set('sigma', v)} step={0.1} sufijo="kg/cm²" />
              <Num label="Profundidad de fundación" value={e.profundidad} onChange={(v) => set('profundidad', v)} step={0.1} sufijo="m" />
            </div>
          </section>

          <section className="pz-card">
            <h3>Flete desde Gualeguaychú</h3>
            <div className="pz-campos">
              <Num label="Distancia a obra" value={e.km} onChange={(v) => set('km', v)} sufijo="km" />
              <Num label="Costo por km" value={p.fleteKm} onChange={(v) => setPr('fleteKm', v)} step={0.1} sufijo="US$/km" />
              <Num label="Carga por viaje" value={p.capacidadViaje} onChange={(v) => setPr('capacidadViaje', v)} step={500} sufijo="kg" />
              <label className="check"><input type="checkbox" checked={p.idaVuelta} onChange={(x) => setPr('idaVuelta', x.target.checked)} /> Cobrar ida y vuelta</label>
            </div>
          </section>

          <section className="pz-card">
            <div className="seccion-head">
              <h3>Precios unitarios (US$ sin IVA)</h3>
              <div className="acciones">
                <button className="sec mini-btn" onClick={() => setVerPrecios(!verPrecios)}>{verPrecios ? 'Ocultar' : 'Editar'}</button>
                <button className="sec mini-btn" onClick={() => setP(PRECIOS_EJEMPLO)}>Restaurar ejemplo</button>
              </div>
            </div>
            <p className="nota rojo">Valores de EJEMPLO para la demo. Reemplazarlos por los costos reales de INSA (se guardan en este navegador).</p>
            {verPrecios && (
              <div className="pz-campos">
                <Num label="Acero (chapa y perfiles)" value={p.aceroMaterial} onChange={(v) => setPr('aceroMaterial', v)} step={0.05} sufijo="/kg" />
                <Num label="Correas galvanizadas" value={p.correasMaterial} onChange={(v) => setPr('correasMaterial', v)} step={0.05} sufijo="/kg" />
                <Num label="Fabricación y pintura" value={p.fabricacion} onChange={(v) => setPr('fabricacion', v)} step={0.05} sufijo="/kg" />
                <Num label="Montaje" value={p.montaje} onChange={(v) => setPr('montaje', v)} step={0.05} sufijo="/kg" />
                <Num label="Chapa colocada" value={p.chapaTecho} onChange={(v) => setPr('chapaTecho', v)} sufijo="/m²" />
                <Num label="Chapa + aislación colocada" value={p.chapaAisl} onChange={(v) => setPr('chapaAisl', v)} sufijo="/m²" />
                <Num label="Panel sándwich colocado" value={p.sandwich} onChange={(v) => setPr('sandwich', v)} sufijo="/m²" />
                <Num label="Mampostería" value={p.mamposteria} onChange={(v) => setPr('mamposteria', v)} sufijo="/m²" />
                <Num label="Hormigón elaborado colocado" value={p.hormigon} onChange={(v) => setPr('hormigon', v)} sufijo="/m³" />
                <Num label="Armadura ADN 420 colocada" value={p.armadura} onChange={(v) => setPr('armadura', v)} step={0.05} sufijo="/kg" />
                <Num label="Excavación" value={p.excavacion} onChange={(v) => setPr('excavacion', v)} sufijo="/m³" />
                <Num label="Gastos indirectos" value={p.indirectos} onChange={(v) => setPr('indirectos', v)} sufijo="%" />
                <Num label="Margen" value={p.margen} onChange={(v) => setPr('margen', v)} sufijo="%" />
              </div>
            )}
          </section>
        </div>

        {/* ---------- Resultado (imprimible) ---------- */}
        <div className="pz-res hoja">
          {!r ? (
            <div className="aviso a-error">Completá todas las medidas con valores mayores a cero.</div>
          ) : (
            <>
              <header className="hoja-head">
                <div>
                  <h2>{EMPRESA.razon}</h2>
                  <div className="small">CUIT {EMPRESA.cuit}</div>
                  <div className="small">{EMPRESA.domicilio}</div>
                </div>
                <div className="hoja-num">
                  <div className="x">PRESUPUESTO ESTIMATIVO</div>
                  <div>Fecha {hoy}</div>
                  <div className="small">Validez sujeta a precio del acero</div>
                </div>
              </header>

              <table className="hoja-datos">
                <tbody>
                  {e.cliente && <tr><td>Cliente</td><td>{e.cliente}</td></tr>}
                  {e.obra && <tr><td>Obra</td><td>{e.obra}</td></tr>}
                  <tr><td>Galpón</td><td>{f1(e.luz)} × {f1(e.largo)} m · altura alero {f1(e.altura)} m · cumbrera {f2(r.geometria.hCumbrera)} m · {r.geometria.nPorticos} pórticos cada {f2(r.geometria.sReal)} m</td></tr>
                  <tr><td>Superficie cubierta</td><td>{f0(r.geometria.areaPlanta)} m²</td></tr>
                  <tr><td>Techo / cerramiento</td><td>{TECHOS[e.techo].nombre} · {CERRAMIENTOS[e.cerramiento].nombre}</td></tr>
                  <tr><td>Ubicación</td><td>{loc.id === 'otra' ? 'A definir' : loc.nombre} · {f0(e.km)} km desde planta</td></tr>
                </tbody>
              </table>

              <div className="pz-precio">
                <div>
                  <div className="kpi-label">Precio estimado (sin IVA)</div>
                  <div className="pz-total">{usd(r.precio)}</div>
                </div>
                <div>
                  <div className="kpi-label">Por m² cubierto</div>
                  <div className="pz-sub">{usd(r.precioM2)}</div>
                </div>
                <div>
                  <div className="kpi-label">Acero total</div>
                  <div className="pz-sub">{f0(r.kg.total)} kg</div>
                  <div className="small muted">{f1(r.kg.porM2)} kg/m²</div>
                </div>
              </div>

              <h3>Esquema de lo ofertado</h3>
              <Esquema e={e} r={r} />

              <h3>Acero estimado por rubro</h3>
              <table>
                <thead><tr><th>Rubro</th><th className="num">kg</th><th className="num">kg/m²</th></tr></thead>
                <tbody>
                  {([
                    ['Pórticos principales (vigas, columnas, cartelas y placas)', r.kg.porticos],
                    ['Columnas de hastial', r.kg.hastiales],
                    ['Arriostramientos y tensores', r.kg.arriostramientos],
                    ['Correas de techo (conformadas)', r.kg.correas],
                    ['Largueros de cerramiento (conformados)', r.kg.largueros],
                  ] as [string, number][]).filter(([, v]) => v > 0).map(([k, v]) => (
                    <tr key={k}><td>{k}</td><td className="num">{f0(v)}</td><td className="num">{f1(v / r.geometria.areaPlanta)}</td></tr>
                  ))}
                  <tr className="total"><td>Total acero</td><td className="num">{f0(r.kg.total)}</td><td className="num">{f1(r.kg.porM2)}</td></tr>
                </tbody>
              </table>

              <h3>Costo por rubro</h3>
              <table>
                <thead><tr><th>Rubro</th><th>Detalle</th><th className="num">US$</th></tr></thead>
                <tbody>
                  {r.filas.map((f) => <tr key={f.rubro}><td>{f.rubro}</td><td className="small">{f.detalle}</td><td className="num">{f0(f.usd)}</td></tr>)}
                  <tr className="total"><td colSpan={2}>Costo directo</td><td className="num">{f0(r.directo)}</td></tr>
                  <tr><td colSpan={2}>Gastos indirectos ({f0(p.indirectos)} %)</td><td className="num">{f0(r.indirectos)}</td></tr>
                  <tr><td colSpan={2}>Margen ({f0(p.margen)} %)</td><td className="num">{f0(r.margen)}</td></tr>
                  <tr className="total"><td colSpan={2}>Precio estimado sin IVA</td><td className="num">{f0(r.precio)}</td></tr>
                </tbody>
              </table>

              <h3>Datos técnicos del predimensionado</h3>
              <div className="pz-tec">
                <table className="mini"><tbody>
                  <tr><td>Velocidad básica V</td><td>{f1(e.V)} m/s</td></tr>
                  <tr><td>Presión dinámica qh</td><td>{f2(r.viento.qh)} kN/m²</td></tr>
                  <tr><td>Succión media en techo</td><td>{f2(r.viento.succionPortico)} kN/m²</td></tr>
                  <tr><td>Presión lateral neta</td><td>{f2(r.viento.presionLateral)} kN/m²</td></tr>
                  <tr><td>Combinación que gobierna</td><td>{r.portico.gobierna}</td></tr>
                </tbody></table>
                <table className="mini"><tbody>
                  <tr><td>Momento de diseño en rodilla</td><td>{f0(r.portico.Mu)} kN·m</td></tr>
                  <tr><td>Altura de viga / columna</td><td>{f0(r.portico.hViga * 1000)} / {f0(r.portico.hCol * 1000)} mm</td></tr>
                  <tr><td>Peso por pórtico</td><td>{f0(r.portico.kgPortico)} kg</td></tr>
                  <tr><td>Correas</td><td>≈ {f1(r.correas.kgmC)} kg/m, h {f0(r.correas.hCorrea * 1000)} mm</td></tr>
                </tbody></table>
                <table className="mini"><tbody>
                  <tr><td>Zapatas de pórtico</td><td>{r.fundaciones.nZapatas} de {f2(r.fundaciones.B)} × {f2(r.fundaciones.B)} × {f2(r.fundaciones.hz)} m</td></tr>
                  <tr><td>Columnas de hastial</td><td>{r.fundaciones.nColHastial} zapatas de 0,90 × 0,90 m</td></tr>
                  <tr><td>Carga / tiro por columna (servicio)</td><td>{f0(r.fundaciones.Nserv)} kN / {r.fundaciones.Tserv > 0 ? f0(r.fundaciones.Tserv) + ' kN' : 'sin tiro'}</td></tr>
                  <tr><td>Hormigón</td><td>{f1(r.fundaciones.volHormigon)} m³ {r.fundaciones.hormigonClase}</td></tr>
                  <tr><td>Flete</td><td>{f0(r.flete.kg)} kg en {r.flete.viajes} viaje(s)</td></tr>
                </tbody></table>
              </div>

              {r.avisos.map((a) => <div key={a} className="aviso a-alerta">{a}</div>)}

              <div className="pz-legal">
                <strong>Importante:</strong> presupuesto estimativo basado en un predimensionado para cotización, no en un cálculo estructural.
                Kilos, secciones y fundaciones definitivos surgen del proyecto ejecutivo firmado por profesional matriculado (CIRSOC 101-2025, 102-2025, 201-2025, 301-2018)
                y del estudio de suelos. No incluye: platea ni contrapiso, puente grúa, portones, aberturas, desagües pluviales, instalaciones, ni IVA.
              </div>

              <details className="pz-supuestos" open>
                <summary>Supuestos del modelo</summary>
                <ol>{SUPUESTOS.map((s) => <li key={s}>{s}</li>)}</ol>
              </details>

              <div className="no-print barra-acciones">
                <button onClick={() => window.print()}>Imprimir / guardar PDF</button>
                <button className="sec" onClick={() => setE(ENTRADA_EJEMPLO)}>Nuevo presupuesto</button>
              </div>
            </>
          )}
        </div>
      </div>
    </div>
  )
}
