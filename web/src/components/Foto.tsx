import { verFoto } from '../lib/fotos'

/** Campo para elegir foto (en el celular abre la cámara) */
export function CampoFoto({ label = 'Foto del comprobante', onChange }: { label?: string; onChange: (f: File | null) => void }) {
  return (
    <label>
      {label}
      <input type="file" accept="image/*,application/pdf" capture="environment" onChange={(e) => onChange(e.target.files?.[0] ?? null)} />
    </label>
  )
}

export function LinkFoto({ ruta }: { ruta?: string | null }) {
  if (!ruta) return null
  return <button type="button" className="link small" onClick={() => verFoto(ruta)}>Ver foto</button>
}
