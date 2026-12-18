import type { Entrada, Resultado } from '../lib/presupuestador'

const f = (x: number, d = 1) => new Intl.NumberFormat('es-AR', { maximumFractionDigits: d }).format(x)

/** Cota lineal con flechas y texto centrado. vertical: texto girado. */
function Cota({ x1, y1, x2, y2, texto, off = 0, vertical = false }: { x1: number; y1: number; x2: number; y2: number; texto: string; off?: number; vertical?: boolean }) {
  const mx = (x1 + x2) / 2, my = (y1 + y2) / 2
  return (
    <g className="ez-cota">
      <line x1={x1} y1={y1} x2={x2} y2={y2} markerStart="url(#ez-f)" markerEnd="url(#ez-f)" />
      <text x={vertical ? mx + off : mx} y={vertical ? my : my + off} transform={vertical ? `rotate(-90 ${mx + off} ${my})` : undefined} textAnchor="middle">{texto}</text>
    </g>
  )
}

function Defs() {
  return (
    <defs>
      <marker id="ez-f" viewBox="0 0 10 10" refX="5" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
        <path d="M0,2 L5,5 L0,8" fill="none" stroke="currentColor" />
      </marker>
      <pattern id="ez-suelo" width="8" height="8" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
        <line x1="0" y1="0" x2="0" y2="8" stroke="#b9a98f" strokeWidth="2" />
      </pattern>
    </defs>
  )
}

/** Vista frontal del pórtico tipo con zapatas */
function Frontal({ e, r }: { e: Entrada; r: Resultado }) {
  const W = 460, Hpx = 300
  const L = e.luz, H = e.altura, hc = r.geometria.hCumbrera
  const Df = r.fundaciones.Df
  const totalH = hc + Df + 0.3
  const s = Math.min((W - 115) / L, (Hpx - 60) / totalH)
  const x0 = 55, yS = 25 + hc * s // nivel de suelo
  const X = (m: number) => x0 + m * s
  const Y = (m: number) => yS - m * s
  const hv = Math.max(r.portico.hViga * s, 3), hcol = Math.max(r.portico.hCol * s, 3)
  const B = r.fundaciones.B, hz = r.fundaciones.hz
  // correas sobre faldones
  const nC = Math.ceil(r.geometria.largoFaldon / 1.5)
  const correas: [number, number][] = []
  for (let i = 0; i <= nC; i++) {
    const t = i / nC
    correas.push([t * L / 2, H + t * (hc - H)], [L - t * L / 2, H + t * (hc - H)])
  }
  const zap = (xc: number) => (
    <g key={xc}>
      <rect className="ez-hormigon" x={X(xc - B / 2)} y={Y(-Df)} width={B * s} height={hz * s} />
      <rect className="ez-hormigon" x={X(xc) - 0.225 * s} y={Y(-Df + hz)} width={0.45 * s} height={(Df - hz) * s} />
    </g>
  )
  return (
    <svg viewBox={`0 0 ${W} ${Hpx}`} className="ez-svg" role="img" aria-label="Vista frontal del pórtico tipo">
      <Defs />
      <text className="ez-tit" x={8} y={14}>Pórtico tipo · vista frontal</text>
      <rect x={X(-B)} y={yS} width={(L + 2 * B) * s} height={(Df + 0.3) * s} fill="url(#ez-suelo)" opacity="0.5" />
      <line className="ez-nt" x1={X(-B)} y1={yS} x2={X(L + B)} y2={yS} />
      {zap(0)}
      {zap(L)}
      {/* columnas */}
      <rect className="ez-acero" x={X(0) - hcol} y={Y(H)} width={hcol} height={H * s} />
      <rect className="ez-acero" x={X(L)} y={Y(H)} width={hcol} height={H * s} />
      {/* vigas con cartela en rodilla */}
      <polygon className="ez-acero" points={`${X(0) - hcol},${Y(H)} ${X(L / 2)},${Y(hc)} ${X(L / 2)},${Y(hc) + hv} ${X(L * 0.12)},${Y(H + 0.12 * (hc - H)) + hv} ${X(0)},${Y(H) + hv * 2}`} />
      <polygon className="ez-acero" points={`${X(L) + hcol},${Y(H)} ${X(L / 2)},${Y(hc)} ${X(L / 2)},${Y(hc) + hv} ${X(L * 0.88)},${Y(H + 0.12 * (hc - H)) + hv} ${X(L)},${Y(H) + hv * 2}`} />
      {correas.map(([cx, cy], i) => <rect key={i} className="ez-correa" x={X(cx) - 2} y={Y(cy) - 4} width={4} height={4} />)}
      {/* cotas */}
      <Cota x1={X(0)} y1={Y(-Df) + hz * s + 14} x2={X(L)} y2={Y(-Df) + hz * s + 14} texto={`Luz ${f(L)} m`} off={-4} />
      <Cota x1={X(0) - hcol - 16} y1={Y(0)} x2={X(0) - hcol - 16} y2={Y(H)} texto={`Alero ${f(H)} m`} off={-5} vertical />
      <Cota x1={X(L) + hcol + 16} y1={Y(0)} x2={X(L) + hcol + 16} y2={Y(hc)} texto={`Cumbrera ${f(hc, 2)} m`} off={13} vertical />
      <text className="ez-nota" x={X(L / 4)} y={Y(H + (hc - H) / 2) + hv + 16} textAnchor="middle">pendiente {f(e.pendiente, 0)} %</text>
      <text className="ez-nota" x={X(L / 2)} y={Y(H * 0.45)} textAnchor="middle">Doble T soldado, h ≈ {f(r.portico.hViga * 1000, 0)} mm</text>
      <text className="ez-nota" x={X(L / 2)} y={Y(H * 0.45) + 13} textAnchor="middle">{f(r.portico.kgPortico, 0)} kg por pórtico</text>
      <text className="ez-nota" x={X(L / 2)} y={Y(0) + 13} textAnchor="middle">Zapatas {f(B, 2)} × {f(B, 2)} × {f(hz, 2)} m a −{f(Df, 2)} m</text>
    </svg>
  )
}

/** Planta con pórticos, columnas, hastiales y arriostramientos */
function Planta({ e, r }: { e: Entrada; r: Resultado }) {
  const W = 460
  const Lg = e.largo, L = e.luz
  const s = Math.min((W - 70) / Lg, 205 / L)
  const x0 = 35, y0 = 52
  const Hpx = Math.max(200, y0 + L * s + 62)
  const X = (m: number) => x0 + m * s
  const Y = (m: number) => y0 + m * s
  const n = r.geometria.nPorticos, sep = r.geometria.sReal
  const xs = Array.from({ length: n }, (_, i) => i * sep)
  const nh = r.fundaciones.nColHastial / 2
  const yh = Array.from({ length: nh }, (_, i) => ((i + 1) * L) / (nh + 1))
  const B = r.fundaciones.B
  const cerr = e.cerramiento !== 'abierto'
  const cruz = (xa: number, xb: number) => (
    <g key={xa} className="ez-arr">
      <line x1={X(xa)} y1={Y(0)} x2={X(xb)} y2={Y(L / 2)} /><line x1={X(xa)} y1={Y(L / 2)} x2={X(xb)} y2={Y(0)} />
      <line x1={X(xa)} y1={Y(L / 2)} x2={X(xb)} y2={Y(L)} /><line x1={X(xa)} y1={Y(L)} x2={X(xb)} y2={Y(L / 2)} />
    </g>
  )
  return (
    <svg viewBox={`0 0 ${W} ${Hpx}`} className="ez-svg" role="img" aria-label="Planta de estructura">
      <Defs />
      <text className="ez-tit" x={8} y={14}>Planta de estructura</text>
      <rect className={cerr ? 'ez-cerr' : 'ez-abierto'} x={X(0)} y={Y(0)} width={Lg * s} height={L * s} />
      <line className="ez-cumbrera" x1={X(0)} y1={Y(L / 2)} x2={X(Lg)} y2={Y(L / 2)} />
      {n > 2 && cruz(0, sep)}
      {n > 3 && cruz(Lg - sep, Lg)}
      {xs.map((x) => (
        <g key={x}>
          <line className="ez-port" x1={X(x)} y1={Y(0)} x2={X(x)} y2={Y(L)} />
          <rect className="ez-zap" x={X(x) - (B * s) / 2} y={Y(0) - (B * s) / 2} width={B * s} height={B * s} />
          <rect className="ez-zap" x={X(x) - (B * s) / 2} y={Y(L) - (B * s) / 2} width={B * s} height={B * s} />
        </g>
      ))}
      {yh.map((y) => [0, Lg].map((x) => <circle key={`${x}-${y}`} className="ez-hast" cx={X(x)} cy={Y(y)} r={3} />))}
      <Cota x1={X(0)} y1={Y(L) + 22} x2={X(Lg)} y2={Y(L) + 22} texto={`Largo ${f(Lg)} m · ${n} pórticos`} off={14} />
      {n > 1 && <Cota x1={X(0)} y1={Y(0) - 16} x2={X(sep)} y2={Y(0) - 16} texto={`${f(sep, 2)} m`} off={-4} />}
      <Cota x1={X(Lg) + 18} y1={Y(0)} x2={X(Lg) + 18} y2={Y(L)} texto={`Luz ${f(L)} m`} off={13} vertical />
      <g className="ez-ley" transform={`translate(${x0}, ${Hpx - 10})`}>
        <rect className="ez-zap" x={0} y={-8} width={8} height={8} /><text x={12} y={0}>Zapata</text>
        <circle className="ez-hast" cx={66} cy={-4} r={3} /><text x={74} y={0}>Col. hastial</text>
        <line className="ez-arr" x1={150} y1={-8} x2={162} y2={0} /><line className="ez-arr" x1={150} y1={0} x2={162} y2={-8} /><text x={166} y={0}>Arriostramiento</text>
        <line className="ez-cumbrera" x1={262} y1={-4} x2={282} y2={-4} /><text x={286} y={0}>Cumbrera</text>
      </g>
    </svg>
  )
}

export default function Esquema({ e, r }: { e: Entrada; r: Resultado }) {
  return (
    <div className="ez">
      <Frontal e={e} r={r} />
      <Planta e={e} r={r} />
      <p className="ez-pie small muted">Esquema ilustrativo a escala aproximada; las secciones y fundaciones son de predimensionado.</p>
    </div>
  )
}
