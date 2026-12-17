import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { Cargando, Seccion } from '../components/ui'

/** Mismo cálculo que insa.cuit_valido: dígito verificador módulo 11 */
export function cuitValido(c: string) {
  const d = c.replace(/\D/g, '')
  if (d.length !== 11) return false
  const w = [5, 4, 3, 2, 7, 6, 5, 4, 3, 2]
  const r = 11 - (w.reduce((s, x, i) => s + x * Number(d[i]), 0) % 11)
  return (r === 11 ? 0 : r === 10 ? 9 : r) === Number(d[10])
}

export default function Clientes() {
  const [edit, setEdit] = useState<any | null>(null)
  const { data, error, recargar } = useCarga(async () => {
    const [cs, obras] = await Promise.all([
      sb.from('clientes').select('*').order('razon_social').then(ok),
      sb.from('obras').select('cliente_id, codigo').then(ok),
    ])
    return { cs: cs as any[], obras: obras as any[] }
  })
  if (!data) return <Cargando error={error} />
  return (
    <Seccion titulo="Clientes" acciones={<button onClick={() => setEdit({ razon_social: '', cuit: '', contacto: '' })}>Nuevo cliente</button>}>
      {edit && <FormCliente inicial={edit} onListo={() => { setEdit(null); recargar() }} onCancelar={() => setEdit(null)} />}
      <table>
        <thead><tr><th>Razón social</th><th>CUIT</th><th>Contacto</th><th>Obras</th><th></th></tr></thead>
        <tbody>
          {data.cs.map((c) => (
            <tr key={c.id}>
              <td>{c.razon_social}</td><td>{c.cuit ?? <span className="muted">sin cargar</span>}</td><td>{c.contacto ?? '—'}</td>
              <td>{data.obras.filter((o) => o.cliente_id === c.id).map((o) => o.codigo).join(', ') || '—'}</td>
              <td><button className="link" onClick={() => setEdit({ ...c, cuit: c.cuit ?? '', contacto: c.contacto ?? '' })}>Editar</button></td>
            </tr>
          ))}
        </tbody>
      </table>
    </Seccion>
  )
}

function FormCliente({ inicial, onListo, onCancelar }: { inicial: any; onListo: () => void; onCancelar: () => void }) {
  const [f, setF] = useState<any>(inicial)
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value })
  const cuitMal = f.cuit && !cuitValido(f.cuit)
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    if (cuitMal) return setErr('El CUIT no es válido (revisá el dígito verificador).')
    const d = f.cuit.replace(/\D/g, '')
    const datos = { razon_social: f.razon_social.trim(), cuit: d ? `${d.slice(0, 2)}-${d.slice(2, 10)}-${d.slice(10)}` : null, contacto: f.contacto || null }
    try {
      ok(f.id ? await sb.from('clientes').update(datos).eq('id', f.id) : await sb.from('clientes').insert(datos))
      onListo()
    } catch (er) { setErr((er as Error).message) }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label className="span2">Razón social<input required value={f.razon_social} onChange={set('razon_social')} /></label>
      <label>CUIT<input value={f.cuit} onChange={set('cuit')} placeholder="30-12345678-9" className={cuitMal ? 'invalido' : ''} />{cuitMal && <span className="rojo small">CUIT inválido</span>}</label>
      <label className="span2">Contacto<input value={f.contacto} onChange={set('contacto')} placeholder="Nombre, teléfono, email" /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">Guardar</button> <button type="button" className="link" onClick={onCancelar}>Cancelar</button></div>
    </form>
  )
}
