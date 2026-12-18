import { createClient } from '@supabase/supabase-js'

const url = import.meta.env.VITE_SUPABASE_URL as string
const key = import.meta.env.VITE_SUPABASE_KEY as string

if (!url || !key) {
  throw new Error('Faltan VITE_SUPABASE_URL y VITE_SUPABASE_KEY (ver web/.env.example)')
}

// Todo el sistema vive en el esquema "insa" del proyecto
export const sb = createClient(url, key, { db: { schema: 'insa' } })

/** Lanza un error legible si la consulta falló */
export function ok<T>(res: { data: T | null; error: { message: string } | null }): T {
  if (res.error) throw new Error(traducirError(res.error.message))
  return res.data as T
}

export function traducirError(msg: string): string {
  if (msg.includes('quien_carga_no_cierra')) return 'Quien cargó el parte no puede cerrarlo: lo cierra otra persona.'
  if (msg.includes('oc_quien_carga_no_aprueba')) return 'Quien cargó la orden de compra no puede aprobarla: la aprueba otra persona.'
  if (msg.includes('quien_carga_no_aprueba')) return 'Quien cargó el gasto no puede aprobarlo ni rechazarlo.'
  if (msg.includes('rechazo_con_motivo')) return 'Para rechazar hay que indicar el motivo.'
  if (msg.includes('partes_obra_id_fecha_key')) return 'Ya existe un parte para esa obra y esa fecha.'
  if (msg.includes('row-level security')) return 'Tu usuario no tiene acceso a INSA. Pedí el alta a Administración.'
  return msg
}
