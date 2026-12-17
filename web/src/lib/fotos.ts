import { sb } from './supabase'

/** Sube una foto al bucket privado "insa" y devuelve su ruta */
export async function subirFoto(archivo: File, carpeta: string): Promise<string> {
  const ext = (archivo.name.split('.').pop() || 'jpg').toLowerCase()
  const ruta = `${carpeta}/${new Date().toISOString().slice(0, 10)}-${crypto.randomUUID()}.${ext}`
  const { error } = await sb.storage.from('insa').upload(ruta, archivo, { contentType: archivo.type })
  if (error) throw new Error('No se pudo subir la foto: ' + error.message)
  return ruta
}

/** Abre la foto con un link temporal (el bucket es privado) */
export async function verFoto(ruta: string) {
  const { data, error } = await sb.storage.from('insa').createSignedUrl(ruta, 600)
  if (error || !data) return alert('No se pudo abrir la foto: ' + (error?.message ?? ''))
  window.open(data.signedUrl, '_blank')
}
