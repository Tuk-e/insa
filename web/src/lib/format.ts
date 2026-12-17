const nf0 = new Intl.NumberFormat('es-AR', { maximumFractionDigits: 0 })
const nf1 = new Intl.NumberFormat('es-AR', { maximumFractionDigits: 1 })
const nf2 = new Intl.NumberFormat('es-AR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })

type N = number | string | null | undefined
const num = (v: N) => (v === null || v === undefined || v === '' ? null : Number(v))

export const n0 = (v: N) => (num(v) === null ? '—' : nf0.format(num(v)!))
export const n1 = (v: N) => (num(v) === null ? '—' : nf1.format(num(v)!))
export const n2 = (v: N) => (num(v) === null ? '—' : nf2.format(num(v)!))
export const ars = (v: N) => (num(v) === null ? '—' : '$ ' + nf0.format(num(v)!))
export const usd = (v: N) => (num(v) === null ? '—' : 'US$ ' + nf0.format(num(v)!))
export const pct = (v: N) => (num(v) === null ? '—' : nf1.format(num(v)!) + ' %')

/** dd/mm/aaaa (NF-08) */
export function fecha(v: string | null | undefined): string {
  if (!v) return '—'
  const [y, m, d] = v.slice(0, 10).split('-')
  return `${d}/${m}/${y}`
}
export function fechaHora(v: string | null | undefined): string {
  if (!v) return '—'
  const d = new Date(v)
  return d.toLocaleString('es-AR', { dateStyle: 'short', timeStyle: 'short' })
}
export const hoy = () => new Date().toLocaleDateString('en-CA')

export const ETIQUETAS: Record<string, string> = {
  // estados de obra
  cotizacion: 'Cotización', adjudicada: 'Adjudicada', en_curso: 'En curso', terminada: 'Terminada', cerrada: 'Cerrada',
  // rubros
  acero: 'Acero', fabricacion: 'Fabricación', montaje: 'Montaje', fundaciones: 'Fundaciones', cerramientos: 'Cerramientos',
  fletes: 'Fletes', gastos_obra: 'Gastos de obra', improductivo: 'Horas improductivas', indirectos: 'Indirectos', otros: 'Otros',
  // órdenes (estados de la planilla de INSA)
  pendiente_aprobacion: 'Pendiente de aprobación', aprobado: 'Aprobado', programado: 'Programado', en_fabricacion: 'En fabricación',
  en_control: 'En control', terminado: 'Terminado', entregado_montaje: 'Entregado a montaje', bloqueado: 'Bloqueado',
  // áreas
  tecnica: 'Técnica', taller: 'Taller', coordinacion: 'Coordinación',
  // pérdidas
  clima: 'Clima', falta_material: 'Falta de material', falta_equipo: 'Falta de equipo o herramienta', cliente: 'Cliente',
  plano_documentacion: 'Plano o documentación', seguridad: 'Seguridad',
  insa: 'INSA', externo: 'Externo',
  // caja
  entrega: 'Entrega de fondos', gasto: 'Gasto', devolucion: 'Devolución', pendiente: 'Pendiente', rechazado: 'Rechazado',
  // remitos
  emitido: 'Emitido', en_viaje: 'En viaje', recibido: 'Recibido', anulado: 'Anulado', interno: 'Interno',
  // partes
  borrador: 'Abierto', cerrado: 'Cerrado',
  // piezas
  en_bom: 'En BOM', despachada: 'Despachada', pendiente_montaje: 'Pendiente de montaje', montada: 'Montada',
  // roles
  direccion: 'Dirección', administracion: 'Administración', gerente_proyectos: 'Gerente de proyectos', supervisor: 'Supervisor',
}
export const et = (k: string | null | undefined) => (k ? ETIQUETAS[k] ?? k : '—')

export const RUBROS = ['acero', 'fabricacion', 'montaje', 'fundaciones', 'cerramientos', 'fletes', 'gastos_obra', 'improductivo', 'indirectos', 'otros']
export const ESTADOS_ORDEN = ['pendiente_aprobacion', 'aprobado', 'programado', 'en_fabricacion', 'en_control', 'terminado', 'entregado_montaje', 'bloqueado']
export const CAUSAS = ['clima', 'falta_material', 'falta_equipo', 'cliente', 'plano_documentacion', 'seguridad', 'otros']
export const RESPONSABLES = ['insa', 'cliente', 'externo']
export const ESTADOS_PIEZA = ['en_bom', 'en_fabricacion', 'terminada', 'despachada', 'pendiente_montaje', 'montada']

/** Exporta filas a CSV (Excel lo abre con ; como separador en configuración regional argentina) */
export function exportarCSV(nombre: string, filas: Record<string, unknown>[]) {
  if (!filas.length) return
  const cols = Object.keys(filas[0])
  const esc = (v: unknown) => {
    const s = v === null || v === undefined ? '' : String(v)
    return /[;"\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
  }
  const csv = '\ufeff' + [cols.join(';'), ...filas.map((f) => cols.map((c) => esc(f[c])).join(';'))].join('\n')
  const a = document.createElement('a')
  a.href = URL.createObjectURL(new Blob([csv], { type: 'text/csv;charset=utf-8' }))
  a.download = nombre + '.csv'
  a.click()
}
