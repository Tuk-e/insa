/**
 * Motor de PREDIMENSIONADO para cotizar galpones de alma llena (pórtico a dos aguas, bases articuladas).
 *
 * NO es un cálculo estructural. Estima kg de acero y fundaciones con fórmulas de pórtico simple
 * (Kleinlogel) y secciones soldadas de chapa, para que la cotización responda a luz, altura, viento y suelo.
 * Cada supuesto está listado en SUPUESTOS y se muestra en pantalla.
 *
 * Normas de referencia (ediciones vigentes por Res. 11/2026): CIRSOC 101-2025 (cargas), 102-2025 (viento),
 * 201-2025 (hormigón), 301-2018 (acero).
 */

// ---------- Catálogos ----------

/** Velocidad básica V (m/s, ráfaga 3 s a 10 m, exp. C) por categoría de riesgo I / II / III-IV.
 *  oficial = tabla de la Fig. 1.5-1D del CIRSOC 102-2025. El resto es estimación por cercanía: verificar en el mapa. */
export const LOCALIDADES: { id: string; nombre: string; km: number; V: [number, number, number]; oficial: boolean; costa?: boolean }[] = [
  { id: 'gualeguaychu', nombre: 'Gualeguaychú (planta)', km: 0, V: [57, 61, 65.5], oficial: false },
  { id: 'parana', nombre: 'Paraná', km: 280, V: [59.4, 63.7, 68.3], oficial: true },
  { id: 'rosario', nombre: 'Rosario', km: 300, V: [57.1, 61.2, 65.7], oficial: true },
  { id: 'amba', nombre: 'Buenos Aires / AMBA', km: 230, V: [51.4, 55.1, 59.1], oficial: true },
  { id: 'zarate', nombre: 'Zárate / Campana', km: 150, V: [54, 58, 62], oficial: false },
  { id: 'laplata', nombre: 'La Plata / Berisso', km: 290, V: [53, 57, 61], oficial: false },
  { id: 'mdp', nombre: 'Mar del Plata', km: 640, V: [58.3, 62.5, 67.0], oficial: true, costa: true },
  { id: 'pinamar', nombre: 'Pinamar / Costa Atlántica', km: 560, V: [57, 61, 65.5], oficial: false, costa: true },
  { id: 'otra', nombre: 'Otra (cargar V y km)', km: 0, V: [55, 59, 63], oficial: false },
]

export const TECHOS = {
  chapa: { nombre: 'Chapa trapezoidal galvanizada', kN: 0.08, kgm2: 5.5 },
  chapa_aisl: { nombre: 'Chapa + aislación (lana de vidrio / espuma)', kN: 0.12, kgm2: 6.5 },
  sandwich: { nombre: 'Panel sándwich (PUR/PIR 50 mm)', kN: 0.14, kgm2: 11 },
} as const

export const CERRAMIENTOS = {
  abierto: { nombre: 'Abierto (tinglado, sin cerramiento)', kgm2: 0 },
  chapa: { nombre: 'Chapa trapezoidal', kgm2: 5.5 },
  chapa_aisl: { nombre: 'Chapa + aislación', kgm2: 6.5 },
  sandwich: { nombre: 'Panel sándwich', kgm2: 11 },
  mamp_chapa: { nombre: 'Mampostería hasta 2,5 m + chapa arriba', kgm2: 5.5 },
} as const

export const SUELOS = [
  { id: 'blando', nombre: 'Blando (arcilla blanda, relleno) · 0,5 kg/cm²', sigma: 0.5 },
  { id: 'medio', nombre: 'Medio (limo / arcilla firme) · 1,0 kg/cm²', sigma: 1.0 },
  { id: 'firme', nombre: 'Firme (tosca, arena compacta) · 1,5 kg/cm²', sigma: 1.5 },
  { id: 'muy_firme', nombre: 'Muy firme (tosca dura) · 2,0 kg/cm²', sigma: 2.0 },
]

// ---------- Tipos ----------

export type Entrada = {
  cliente: string
  obra: string
  luz: number // m
  largo: number // m
  altura: number // m, al alero
  pendiente: number // %
  separacion: number // m entre pórticos
  techo: keyof typeof TECHOS
  cerramiento: keyof typeof CERRAMIENTOS
  cerrarFrentes: boolean // cerramiento en los hastiales
  localidad: string
  V: number // m/s, velocidad básica adoptada
  categoria: 1 | 2 | 3 // I, II, III-IV
  exposicion: 'B' | 'C' | 'D'
  costa: boolean // a menos de 1 km del mar
  sigma: number // kg/cm², tensión admisible del suelo
  profundidad: number // m, cota de fundación
  km: number // distancia desde Gualeguaychú
}

export type Precios = {
  aceroMaterial: number // USD/kg (plancha y perfiles, con desperdicio)
  fabricacion: number // USD/kg (corte, armado, soldadura, pintura)
  correasMaterial: number // USD/kg perfiles conformados galvanizados
  montaje: number // USD/kg (equipo, grúa, viáticos)
  chapaTecho: number // USD/m² colocado
  sandwich: number // USD/m² colocado
  chapaAisl: number // USD/m² colocado
  mamposteria: number // USD/m²
  hormigon: number // USD/m³ elaborado y colocado
  armadura: number // USD/kg ADN 420 colocado
  excavacion: number // USD/m³
  fleteKm: number // USD por km recorrido (camión con carretón)
  capacidadViaje: number // kg por viaje
  idaVuelta: boolean
  indirectos: number // % sobre costo directo
  margen: number // % sobre costo total
}

export const PRECIOS_EJEMPLO: Precios = {
  aceroMaterial: 1.45,
  fabricacion: 1.1,
  correasMaterial: 1.9,
  montaje: 0.7,
  chapaTecho: 18,
  chapaAisl: 26,
  sandwich: 48,
  mamposteria: 40,
  hormigon: 190,
  armadura: 1.8,
  excavacion: 25,
  fleteKm: 2.2,
  capacidadViaje: 18000,
  idaVuelta: true,
  indirectos: 12,
  margen: 15,
}

export const ENTRADA_EJEMPLO: Entrada = {
  cliente: '',
  obra: '',
  luz: 20,
  largo: 40,
  altura: 6,
  pendiente: 10,
  separacion: 6,
  techo: 'chapa',
  cerramiento: 'chapa',
  cerrarFrentes: true,
  localidad: 'gualeguaychu',
  V: 61,
  categoria: 2,
  exposicion: 'C',
  costa: false,
  sigma: 1.0,
  profundidad: 1.5,
  km: 0,
}

// ---------- Constantes de cálculo ----------

const FY = 235 // MPa, chapa F-24 (conservador frente a A36 = 250)
const PHI = 0.9
const RHO = 7850 // kg/m³
const LR = 0.58 // kN/m², sobrecarga de techo con reducción por área (CIRSOC 101)
const FACTOR_INESTAB = 1.15 // pandeo lateral, flexocompresión y deformaciones: margen sobre la flexión pura
const FACTOR_ACARTELADO = 0.8 // viga y columna de sección variable: el peso medio es ~80 % del de la sección de rodilla
const FACTOR_CONEX = 1.15 // cartelas, placas base, rigidizadores, bulones
const SEP_CORREAS = 1.5 // m

/** Kz según ASCE 7 / CIRSOC 102-2025 (exposición B, C, D) */
function kz(z: number, exp: 'B' | 'C' | 'D') {
  const t = { B: { a: 7, zg: 365.76, zmin: 9.1 }, C: { a: 9.5, zg: 274.32, zmin: 4.6 }, D: { a: 11.5, zg: 213.36, zmin: 4.6 } }[exp]
  return 2.01 * Math.pow(Math.max(z, t.zmin) / t.zg, 2 / t.a)
}

/** Kg/m de un perfil doble T soldado de altura h (m) que debe dar módulo plástico Z (m³).
 *  Z ≈ 0,42·A·h para secciones económicas; espesor mínimo práctico de chapa → piso de área. */
function kgmDobleT(Z: number, h: number) {
  const A = Math.max(Z / (0.42 * h), h * 0.006 + 2 * 0.15 * 0.008) // alma 6 mm, alas 150x8 mínimo
  return A * RHO
}

/** Kg/m de una correa C/Z conformada de altura h (m) para módulo elástico S (m³). S ≈ A·h/3,5 */
function kgmCorrea(S: number, h: number) {
  const A = Math.max((S * 3.5) / h, 4.6e-4) // mínimo C100x50x15x2 ≈ 3,6 kg/m
  return A * RHO
}

const clamp = (x: number, a: number, b: number) => Math.min(Math.max(x, a), b)

// ---------- Cálculo ----------

export type Resultado = ReturnType<typeof calcularUnaVez>

export function calcular(e: Entrada, p: Precios, dEstructura = 0.2, iter = 0): ReturnType<typeof calcularUnaVez> {
  const res = calcularUnaVez(e, p, dEstructura)
  // itera el peso propio supuesto hasta que coincida con el estimado (±0,01 kN/m²)
  if (iter < 4 && Math.abs(res.ppReal - dEstructura) > 0.01) return calcular(e, p, res.ppReal, iter + 1)
  return res
}

function calcularUnaVez(e: Entrada, p: Precios, dEstructura: number) {
  const L = e.luz, H = e.altura, s = e.separacion
  const tan = e.pendiente / 100
  const hCumbrera = H + (L / 2) * tan
  const largoFaldon = (L / 2) * Math.sqrt(1 + tan * tan)
  const nVanos = Math.max(1, Math.round(e.largo / s))
  const sReal = e.largo / nVanos
  const nPorticos = nVanos + 1
  const areaPlanta = L * e.largo
  const areaTecho = 2 * largoFaldon * e.largo
  const perimLat = 2 * e.largo
  const areaLaterales = e.cerramiento === 'abierto' ? 0 : perimLat * H
  const areaFrentes = e.cerramiento === 'abierto' || !e.cerrarFrentes ? 0 : 2 * (L * H + (L / 2) * (L / 2) * tan)
  const areaCerr = areaLaterales + areaFrentes
  const cerrado = e.cerramiento !== 'abierto'

  // --- Viento (CIRSOC 102-2025, procedimiento direccional simplificado) ---
  const hMedia = (H + hCumbrera) / 2
  const Kz = kz(hMedia, e.exposicion)
  const qh = (0.613 * Kz * 1 * 0.85 * 1 * e.V * e.V) / 1000 // kN/m², Kzt = 1, Kd = 0,85, Ke = 1
  const G = 0.85
  const GCpi = cerrado ? 0.18 : 0 // edificio cerrado; tinglado abierto sin presión interior
  const succionTecho = qh * (G * 0.9 + GCpi) // kN/m², local para correas (Cp = −0,9 borde de barlovento)
  const succionPortico = qh * (G * 0.5 + GCpi) // kN/m², media del pórtico (faldón barlovento −0,7 / sotavento −0,3)
  const presionLateral = cerrado ? qh * G * (0.8 + 0.5) : qh * 1.3 * 0.5 // kN/m², barlovento + sotavento

  // --- Cargas en el pórtico (kN/m de faldón) ---
  const dCubierta = TECHOS[e.techo].kN
  const D = (dCubierta + dEstructura) * sReal
  const Lr = LR * sReal
  const W = succionPortico * sReal
  const Wlat = presionLateral * sReal // kN/m de altura de columna

  // --- Momento en rodilla (pórtico biarticulado, Kleinlogel con I viga = I columna) ---
  const k = H / L
  const mRodilla = (w: number) => (w * L * L) / (4 * (2 * k + 3))
  const mGrav = mRodilla(1.2 * D + 1.6 * Lr)
  const mVientoGrav = Math.abs(mRodilla(1.2 * D + 0.5 * Lr - W)) + (Wlat * H * H) / 2
  const mSuccion = Math.abs(mRodilla(0.9 * D - W)) + (Wlat * H * H) / 2
  const Mu = Math.max(mGrav, mVientoGrav, mSuccion) * FACTOR_INESTAB // kN·m
  const gobierna = Mu / FACTOR_INESTAB === mGrav ? 'gravitatoria (1,2D + 1,6Lr)' : mSuccion >= mVientoGrav ? 'viento con succión (0,9D + 1,0W)' : 'viento (1,2D + 1,0W + 0,5Lr)'

  const Zreq = (Mu * 1e3) / (PHI * FY * 1e6) // m³
  const hViga = clamp(L / 30, 0.3, 1.2)
  const hCol = clamp(hViga * 1.1, 0.3, 1.3)
  const kgmViga = kgmDobleT(Zreq, hViga)
  const kgmCol = kgmDobleT(Zreq, hCol)
  const kgPorticoBase = (2 * largoFaldon * kgmViga + 2 * H * kgmCol) * FACTOR_ACARTELADO
  const kgPortico = kgPorticoBase * FACTOR_CONEX
  // Los 2 pórticos extremos se aligeran con columnas de hastial (aprox. 75 % + columnas de viento)
  const nColHastial = cerrado && e.cerrarFrentes ? Math.max(0, Math.ceil(L / 6) - 1) * 2 : 0
  const hColHastialMedia = H + (L / 4) * tan
  const mColHastial = (presionLateral * 6 * hColHastialMedia * hColHastialMedia) / 8
  const kgmColHastial = kgmDobleT((mColHastial * 1.4e3) / (PHI * FY * 1e6), clamp(hColHastialMedia / 25, 0.2, 0.5))
  const kgPorticos = (nPorticos - 2) * kgPortico + 2 * kgPortico * 0.75
  const kgHastiales = nColHastial * hColHastialMedia * kgmColHastial * FACTOR_CONEX

  // --- Correas de techo (vigas simples de luz = separación de pórticos) ---
  const wCorrea = Math.max(1.2 * (dCubierta + 0.05) + 1.6 * LR, Math.abs(0.9 * (dCubierta + 0.05) - succionTecho)) * SEP_CORREAS
  const Scorrea = ((wCorrea * sReal * sReal) / 10) * 1e3 / (PHI * 235e6) // correas solapadas (continuas)
  const hCorrea = clamp(sReal / 35, 0.1, 0.25)
  const kgmC = kgmCorrea(Scorrea, hCorrea)
  const nLineasTecho = 2 * (Math.ceil(largoFaldon / SEP_CORREAS) + 1)
  const kgCorreas = nLineasTecho * e.largo * kgmC * 1.08 // empalmes y tillas

  // --- Largueros de cerramiento ---
  let kgLargueros = 0
  let kgmL = 0
  if (cerrado) {
    const altLarg = e.cerramiento === 'mamp_chapa' ? Math.max(H - 2.5, 0) : H
    const wL = presionLateral * SEP_CORREAS
    kgmL = kgmCorrea(((wL * sReal * sReal) / 10) * 1e3 / (PHI * 235e6), hCorrea)
    const nLineas = Math.ceil(altLarg / SEP_CORREAS)
    kgLargueros = (nLineas * perimLat + (areaFrentes > 0 ? nLineas * 2 * L : 0)) * kgmL * 1.08
  }

  // --- Arriostramientos (cruces de San Andrés en techo y laterales, tensores) ---
  const kgArriostr = areaTecho * 1.8 + (cerrado ? areaLaterales * 0.8 : perimLat * H * 1.2)

  const kgEstructura = kgPorticos + kgHastiales + kgArriostr
  const kgConformados = kgCorreas + kgLargueros
  const kgAcero = kgEstructura + kgConformados

  // Peso propio estimado de la estructura (se itera en calcular)
  const ppReal = (kgAcero * 9.81) / 1000 / areaTecho

  // --- Fundaciones (zapatas aisladas, cargas de servicio, viento de servicio = 0,6 W) ---
  const area = sReal * (L / 2) // m² tributarios por columna
  const Nserv = (dCubierta + ppReal + LR) * area + (cerrado ? 0.1 * H * sReal : 0) // kN, incluye cerramiento lateral
  const Tserv = (0.6 * succionPortico - 0.9 * (dCubierta + ppReal)) * area // kN, arrancamiento neto
  const sigmaKN = e.sigma * 98.07 // kN/m²
  const Df = e.profundidad
  const ped = 0.45 // m lado del pedestal
  let B = Math.max(1.0, Math.sqrt((Nserv * 1.15) / sigmaKN)) // 15 % por peso propio de zapata
  let hz = Math.max(0.5, (B - ped) / 4)
  const pesoResistente = (b: number, h: number) => b * b * h * 24 + ped * ped * (Df - h) * 24 + (b * b - ped * ped) * (Df - h) * 17
  let it = 0
  while (Tserv > 0 && pesoResistente(B, hz) < 1.5 * Tserv && it < 60) {
    B += 0.05
    hz = Math.max(0.5, (B - ped) / 4)
    it++
  }
  B = Math.ceil(B * 20) / 20
  hz = Math.ceil(hz * 20) / 20
  const nZapatas = nPorticos * 2
  const volZapata = B * B * hz + ped * ped * (Df - hz + 0.15)
  // columnas de hastial: zapata chica fija
  const volZapHast = 0.9 * 0.9 * 0.5 + 0.35 * 0.35 * (Df - 0.5 + 0.15)
  const volHormigon = nZapatas * volZapata + nColHastial * volZapHast
  const volLimpieza = (nZapatas * B * B + nColHastial * 0.81) * 0.05
  const volExcav = (nZapatas * (B + 0.3) ** 2 + nColHastial * 1.2 * 1.2) * Df
  const kgArmadura = volHormigon * 50
  const hormigonClase = e.costa ? 'H-35 (ambiente marino M2, a < 1 km de la costa)' : 'H-25 (A1/A3)'
  const factorHormigon = e.costa ? 1.12 : 1

  // --- Cubiertas y cerramientos (m² y kg para el flete) ---
  const precioM2 = (t: string) => (t === 'sandwich' ? p.sandwich : t === 'chapa_aisl' ? p.chapaAisl : p.chapaTecho)
  const kgChapas = areaTecho * TECHOS[e.techo].kgm2 + areaCerr * CERRAMIENTOS[e.cerramiento].kgm2
  const areaMamp = e.cerramiento === 'mamp_chapa' ? Math.min(2.5, H) * (perimLat + (areaFrentes > 0 ? 2 * L : 0)) : 0
  const areaChapaCerr = Math.max(0, areaCerr - areaMamp)

  // --- Flete desde Gualeguaychú ---
  const kgFlete = kgAcero + kgChapas
  const viajes = Math.max(1, Math.ceil(kgFlete / p.capacidadViaje))
  const kmRecorridos = viajes * e.km * (p.idaVuelta ? 2 : 1)

  // --- Costos (USD, sin IVA) ---
  const filas: { rubro: string; detalle: string; usd: number }[] = []
  const add = (rubro: string, detalle: string, usd: number) => filas.push({ rubro, detalle, usd })
  add('Acero estructural', `${n(kgEstructura)} kg × US$ ${d2(p.aceroMaterial)}/kg`, kgEstructura * p.aceroMaterial)
  add('Correas y largueros', `${n(kgConformados)} kg × US$ ${d2(p.correasMaterial)}/kg`, kgConformados * p.correasMaterial)
  add('Fabricación y pintura', `${n(kgEstructura + kgConformados * 0.3)} kg equiv. × US$ ${d2(p.fabricacion)}/kg`, (kgEstructura + kgConformados * 0.3) * p.fabricacion)
  add('Montaje', `${n(kgAcero)} kg × US$ ${d2(p.montaje)}/kg`, kgAcero * p.montaje)
  add('Cubierta', `${n(areaTecho)} m² ${TECHOS[e.techo].nombre}`, areaTecho * precioM2(e.techo))
  if (areaCerr > 0) {
    const tipo = e.cerramiento === 'mamp_chapa' ? 'chapa' : e.cerramiento
    add('Cerramientos', `${n(areaChapaCerr)} m² ${CERRAMIENTOS[e.cerramiento].nombre}`, areaChapaCerr * precioM2(tipo))
    if (areaMamp > 0) add('Mampostería', `${n(areaMamp)} m²`, areaMamp * p.mamposteria)
  }
  add('Fundaciones: hormigón', `${d1(volHormigon + volLimpieza)} m³ ${hormigonClase}`, (volHormigon * factorHormigon + volLimpieza * 0.7) * p.hormigon)
  add('Fundaciones: armadura', `${n(kgArmadura)} kg ADN 420`, kgArmadura * p.armadura)
  add('Fundaciones: excavación', `${d1(volExcav)} m³`, volExcav * p.excavacion)
  add('Flete', `${viajes} viaje(s) × ${n(e.km)} km${p.idaVuelta ? ' ida y vuelta' : ''} × US$ ${d2(p.fleteKm)}/km`, kmRecorridos * p.fleteKm)

  const directo = filas.reduce((t, f) => t + f.usd, 0)
  const indirectos = (directo * p.indirectos) / 100
  const costo = directo + indirectos
  const margen = (costo * p.margen) / 100
  const precio = costo + margen

  return {
    geometria: { L, H, hCumbrera, largoFaldon, nPorticos, sReal, areaPlanta, areaTecho, areaCerr },
    viento: { Kz, qh, succionTecho, succionPortico, presionLateral, V: e.V },
    portico: { Mu, gobierna, hViga, hCol, kgmViga, kgmCol, kgPortico },
    kg: {
      porticos: kgPorticos,
      hastiales: kgHastiales,
      arriostramientos: kgArriostr,
      correas: kgCorreas,
      largueros: kgLargueros,
      total: kgAcero,
      porM2: kgAcero / areaPlanta,
      chapas: kgChapas,
    },
    correas: { kgmC, kgmL, hCorrea },
    fundaciones: { nZapatas, B, hz, Df, ped, Nserv, Tserv, volHormigon: volHormigon + volLimpieza, kgArmadura, volExcav, hormigonClase, nColHastial },
    flete: { kg: kgFlete, viajes, kmRecorridos },
    filas,
    directo,
    indirectos,
    costo,
    margen,
    precio,
    precioM2: precio / areaPlanta,
    ppReal,
    avisos: [alertasGeometria(e)].filter(Boolean) as string[],
  }
}

function alertasGeometria(e: Entrada): string | null {
  const a: string[] = []
  if (e.luz > 40) a.push('Luz mayor a 40 m: conviene reticulado o pórtico con columnas intermedias; el ratio de alma llena deja de ser representativo.')
  if (e.luz < 8) a.push('Luz menor a 8 m: el mínimo práctico de chapas domina el peso; el resultado sobrestima.')
  if (e.altura > 12) a.push('Altura mayor a 12 m: la deformación lateral suele gobernar y el predimensionado subestima.')
  if (e.separacion > 8) a.push('Separación de pórticos mayor a 8 m: las correas dejan de ser conformadas simples.')
  if (e.pendiente < 5) a.push('Pendiente menor a 5 %: revisar escurrimiento y acumulación de agua (ponding).')
  return a.length ? a.join(' ') : null
}

const d2 = (x: number) => new Intl.NumberFormat('es-AR', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(x)
const d1 = (x: number) => new Intl.NumberFormat('es-AR', { maximumFractionDigits: 1 }).format(x)
const n = (x: number) => new Intl.NumberFormat('es-AR', { maximumFractionDigits: 0 }).format(x)

export const SUPUESTOS = [
  'Pórtico a dos aguas de alma llena (doble T soldado de chapa F-24), bases articuladas y nudos rígidos en la rodilla. Momento de rodilla por fórmula de Kleinlogel con inercias iguales en viga y columna.',
  'Sección: altura de viga ≈ luz/30 (entre 300 y 1200 mm); módulo plástico ≈ 0,42·A·h. Sección variable (acartelada): peso medio 80 % del de la sección de rodilla. Se suma 15 % por pandeo lateral y flexocompresión y 15 % por cartelas, placas base, rigidizadores y bulones.',
  'Pórticos extremos al 75 % con columnas de hastial cada 6 m. Sin puente grúa, entrepisos, aleros, marquesinas ni cargas colgadas.',
  'Cargas: cubierta según tipo; peso propio de la estructura iterado hasta coincidir con el acero estimado; sobrecarga de techo 0,58 kN/m² (CIRSOC 101, mínimo con reducción por área). Sin nieve ni sismo (zona 0 en Entre Ríos, Buenos Aires y Santa Fe; fuera de esa zona no aplicar).',
  'Viento CIRSOC 102-2025: qh = 0,613·Kz·Kzt·Kd·Ke·V² con Kzt = 1, Kd = 0,85, Ke = 1. Velocidades de estado límite último, combinadas con factor 1,0 (1,2D + 1,0W y 0,9D + 1,0W). G = 0,85, GCpi = ±0,18 (cerrado), Cp techo medio −0,5 para el pórtico (−0,7 barlovento / −0,3 sotavento) y −0,9 para correas; paredes +0,8 / −0,5.',
  'Las velocidades marcadas "oficial" salen de la tabla de la Fig. 1.5-1D del CIRSOC 102-2025; las demás son estimaciones por cercanía y deben leerse en el mapa (Fig. 1.5-1A a C) para la ubicación exacta.',
  'Correas C/Z conformadas cada 1,5 m, solapadas sobre los pórticos (M = wl²/10); largueros de cerramiento con la presión lateral. Arriostramientos 1,8 kg/m² de techo + 0,8 kg/m² de pared.',
  'Zapatas aisladas por cargas de servicio (viento de servicio = 0,6 W). Arrancamiento: peso de hormigón y suelo ≥ 1,5 veces el tiro neto. Zapata rígida (altura ≥ vuelo/2), pedestal 45×45 cm, 50 kg/m³ de armadura. No incluye platea, contrapiso, vigas de fundación ni pilotes.',
  'Hormigón según CIRSOC 201-2025: H-25 para clases A1/A3; H-35 si la obra está a menos de 1 km de la costa (M2). La tensión del suelo es un dato de entrada: sin estudio de suelos el precio de fundaciones no es firme.',
  'Flete desde la planta de Gualeguaychú: viajes = kg (acero + chapas) / capacidad por viaje; costo = viajes × km × US$/km (ida y vuelta si se marca).',
  'Precios en US$ sin IVA. Los valores cargados son de EJEMPLO para la demo: reemplazarlos por los costos reales de INSA.',
]
