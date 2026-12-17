import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { useAuth } from '../lib/auth'
import { ars, et, exportarCSV, fecha, hoy } from '../lib/format'
import { Aviso, Cargando, Estado, Kpi, Seccion } from '../components/ui'
import { CampoFoto, LinkFoto } from '../components/Foto'
import { subirFoto } from '../lib/fotos'

const RUBROS_GASTO = ['Combustible', 'Comida', 'Alojamiento', 'Ferretería', 'Peajes', 'Movilidad', 'Otros']

export default function Caja() {
  const { perfil } = useAuth()
  const [cajaId, setCajaId] = useState<number | null>(null)
  const [form, setForm] = useState<'gasto' | 'entrega' | null>(null)
  const { data, error, recargar } = useCarga(async () => {
    const [cajas, obras] = await Promise.all([
      sb.from('v_cajas').select('*').order('lider').then(ok),
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
    ])
    const sel = cajaId ?? (cajas as any[])[0]?.id
    const movs = sel ? ok(await sb.from('caja_movimientos').select('*, obras(codigo)').eq('caja_id', sel).order('fecha', { ascending: false }).order('id', { ascending: false })) : []
    return { cajas: cajas as any[], obras: obras as any[], movs: movs as any[], sel }
  }, [cajaId])
  if (!data) return <Cargando error={error} />
  const caja = data.cajas.find((c) => c.id === data.sel)

  const revisar = async (m: any, estado: 'aprobado' | 'rechazado') => {
    let motivo_rechazo = null
    if (estado === 'rechazado') {
      motivo_rechazo = prompt('Motivo del rechazo')
      if (!motivo_rechazo) return
    }
    try {
      ok(await sb.from('caja_movimientos').update({ estado, motivo_rechazo, revisado_por: perfil!.id, revisado_en: new Date().toISOString() }).eq('id', m.id))
    } catch (e) {
      alert((e as Error).message)
    }
    recargar()
  }

  return (
    <>
      <h1>Caja chica y rendiciones</h1>
      <table>
        <thead><tr><th>Líder de cuadrilla</th><th>Obra</th><th className="num">Fondo fijo</th><th className="num">Saldo</th><th className="num">Saldo proyectado</th><th className="num">Por aprobar</th><th className="num">A reponer</th></tr></thead>
        <tbody>
          {data.cajas.map((c) => (
            <tr key={c.id} className={c.id === data.sel ? 'sel' : 'clic'} onClick={() => setCajaId(c.id)}>
              <td>{c.lider} <span className="muted">({c.legajo})</span></td>
              <td>{c.obra_actual ?? '—'}</td>
              <td className="num">{ars(c.fondo_fijo)}</td>
              <td className="num">{ars(c.saldo)}</td>
              <td className="num">{ars(c.saldo_proyectado)}</td>
              <td className="num">{c.cant_pendientes > 0 ? `${c.cant_pendientes} · ${ars(c.gastos_pendientes)}` : '—'}</td>
              <td className="num"><strong>{ars(c.a_reponer)}</strong></td>
            </tr>
          ))}
        </tbody>
      </table>
      <p className="muted nota">Saldo = entregado − gastos aprobados − devoluciones. Saldo proyectado descuenta también lo cargado sin aprobar. A reponer = fondo fijo − saldo.</p>

      {caja && (
        <Seccion
          titulo={`Movimientos de ${caja.lider}`}
          acciones={
            <>
              <button onClick={() => setForm(form === 'gasto' ? null : 'gasto')}>Cargar gasto</button>
              <button className="sec" onClick={() => setForm(form === 'entrega' ? null : 'entrega')}>Registrar entrega / reposición</button>
              <button className="sec" onClick={() => exportarCSV(`caja-${caja.legajo}`, data.movs.map(({ obras, ...m }) => ({ ...m, obra: obras?.codigo })))}>Exportar</button>
            </>
          }
        >
          <div className="kpis">
            <Kpi label="Entregado" valor={ars(caja.entregado)} />
            <Kpi label="Rendido y aprobado" valor={ars(caja.gastos_aprobados)} />
            <Kpi label="Saldo en mano" valor={ars(caja.saldo)} sub={`proyectado ${ars(caja.saldo_proyectado)}`} />
            <Kpi label="A reponer" valor={ars(caja.a_reponer)} tono="azul" />
          </div>
          {form && <FormMov tipo={form} cajaId={caja.id} obras={data.obras} onListo={() => { setForm(null); recargar() }} />}
          <table>
            <thead><tr><th>Fecha</th><th>Tipo</th><th>Obra</th><th>Rubro</th><th>Detalle</th><th>Comprobante</th><th className="num">Monto</th><th>Estado</th><th></th></tr></thead>
            <tbody>
              {data.movs.map((m) => (
                <tr key={m.id}>
                  <td>{fecha(m.fecha)}</td>
                  <td>{et(m.tipo)}</td>
                  <td>{m.obras?.codigo ?? '—'}</td>
                  <td>{m.rubro ?? '—'}</td>
                  <td>{m.descripcion}{m.motivo_rechazo && <div className="rojo small">Rechazado: {m.motivo_rechazo}</div>}</td>
                  <td className="small">{m.comprobante ?? '—'} <LinkFoto ruta={m.foto} /></td>
                  <td className={`num ${m.tipo === 'entrega' ? 'verde' : ''}`}>{m.tipo === 'entrega' ? '+' : '−'} {ars(m.monto)}</td>
                  <td><Estado v={m.estado} /></td>
                  <td className="nowrap">
                    {m.estado === 'pendiente' && (m.cargado_por === perfil?.id ? <span className="muted small">lo aprueba otro</span> : (
                      <>
                        <button className="mini-btn" onClick={() => revisar(m, 'aprobado')}>Aprobar</button>
                        <button className="mini-btn sec" onClick={() => revisar(m, 'rechazado')}>Rechazar</button>
                      </>
                    ))}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </Seccion>
      )}
      <Aviso>Sin señal en obra, el líder manda la foto del comprobante por WhatsApp y Coordinación la carga a su nombre con la fecha real del gasto. Desde el celular, el botón de foto abre la cámara.</Aviso>
    </>
  )
}

function FormMov({ tipo, cajaId, obras, onListo }: { tipo: 'gasto' | 'entrega'; cajaId: number; obras: any[]; onListo: () => void }) {
  const [f, setF] = useState<any>({ caja_id: cajaId, tipo, fecha: hoy(), rubro: tipo === 'gasto' ? 'Combustible' : null })
  const [err, setErr] = useState<string | null>(null)
  const [foto, setFoto] = useState<File | null>(null)
  const [enviando, setEnviando] = useState(false)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.value || null })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    setEnviando(true)
    try {
      const ruta = foto ? await subirFoto(foto, 'comprobantes') : null
      ok(await sb.from('caja_movimientos').insert({ ...f, foto: ruta }))
      onListo()
    } catch (e) { setErr((e as Error).message) } finally { setEnviando(false) }
  }
  return (
    <form className="form-grid caja-form" onSubmit={guardar}>
      {tipo === 'entrega' && (
        <label>Tipo<select value={f.tipo} onChange={set('tipo')}><option value="entrega">Entrega / reposición</option><option value="devolucion">Devolución del líder</option></select></label>
      )}
      <label>Fecha real<input type="date" value={f.fecha} max={hoy()} onChange={set('fecha')} required /></label>
      <label>Monto<input type="number" step="0.01" min="0.01" onChange={set('monto')} required /></label>
      {tipo === 'gasto' && (
        <>
          <label>Obra<select required onChange={set('obra_id')}><option value="">Elegir…</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select></label>
          <label>Rubro<select value={f.rubro} onChange={set('rubro')}>{RUBROS_GASTO.map((r) => <option key={r}>{r}</option>)}</select></label>
          <label>N° de comprobante<input onChange={set('comprobante')} placeholder="Ticket / FC B 0001-…" /></label>
          <CampoFoto onChange={setFoto} />
        </>
      )}
      <label className="span2">Detalle<input onChange={set('descripcion')} /></label>
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit" disabled={enviando}>{enviando ? 'Guardando…' : 'Guardar'}</button></div>
    </form>
  )
}
