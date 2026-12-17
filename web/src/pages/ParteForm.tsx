import { useEffect, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useAuth } from '../lib/auth'
import { CAUSAS, et, fechaHora, hoy, RESPONSABLES } from '../lib/format'
import { Aviso, Cargando, Estado } from '../components/ui'

type Linea = { empleado_id: number; nombre: string; convenio: string; presente: boolean; horas_normales: number; horas_extra: number; tarea: string }
type Perdida = { causa: string; responsable: string; horas_hombre: number; descripcion: string }

export default function ParteForm() {
  const { id } = useParams()
  const nav = useNavigate()
  const { perfil } = useAuth()
  const [obras, setObras] = useState<any[]>([])
  const [empleados, setEmpleados] = useState<any[]>([])
  const [parte, setParte] = useState<any>({ fecha: hoy(), clima: 'Bueno', kg_montados: 0 })
  const [lineas, setLineas] = useState<Linea[]>([])
  const [perdidas, setPerdidas] = useState<Perdida[]>([])
  const [err, setErr] = useState<string | null>(null)
  const [listo, setListo] = useState(false)
  const soloLectura = parte.estado === 'cerrado'

  useEffect(() => {
    ;(async () => {
      const [o, e] = await Promise.all([
        sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
        sb.from('empleados').select('*').eq('activo', true).order('nombre').then(ok),
      ])
      setObras(o as any[])
      setEmpleados(e as any[])
      if (id) {
        const p: any = ok(await sb.from('partes').select('*, parte_lineas(*), parte_perdidas(*)').eq('id', id).single())
        setParte(p)
        setPerdidas(p.parte_perdidas.map((x: any) => ({ ...x })))
        setLineas(armarLineas(e as any[], p.obra_id, p.parte_lineas))
      }
      setListo(true)
    })().catch((e) => setErr(e.message))
  }, [id])

  // Personal de la obra precargado: se marca quién estuvo
  function armarLineas(emps: any[], obraId: number, existentes: any[] = []): Linea[] {
    const ids = new Set(existentes.map((l) => l.empleado_id))
    return emps
      .filter((e) => e.obra_id === obraId || ids.has(e.id) || e.convenio === 'UOM')
      .map((e) => {
        const l = existentes.find((x) => x.empleado_id === e.id)
        return {
          empleado_id: e.id, nombre: e.nombre, convenio: e.convenio,
          presente: l ? true : existentes.length === 0 && e.obra_id === obraId,
          horas_normales: l?.horas_normales ?? 9, horas_extra: l?.horas_extra ?? 0, tarea: l?.tarea ?? '',
        }
      })
  }

  const elegirObra = (obraId: number) => {
    setParte({ ...parte, obra_id: obraId })
    setLineas(armarLineas(empleados, obraId))
  }
  const setL = (i: number, k: keyof Linea, v: any) => setLineas(lineas.map((l, j) => (j === i ? { ...l, [k]: v } : l)))
  const setP = (i: number, k: keyof Perdida, v: any) => setPerdidas(perdidas.map((l, j) => (j === i ? { ...l, [k]: v } : l)))

  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    setErr(null)
    try {
      const datos = { obra_id: parte.obra_id, fecha: parte.fecha, clima: parte.clima, tareas: parte.tareas, kg_montados: Number(parte.kg_montados) || 0, novedades: parte.novedades }
      let parteId = parte.id
      if (parteId) {
        ok(await sb.from('partes').update(datos).eq('id', parteId))
        ok(await sb.from('parte_lineas').delete().eq('parte_id', parteId))
        ok(await sb.from('parte_perdidas').delete().eq('parte_id', parteId))
      } else {
        parteId = (ok(await sb.from('partes').insert(datos).select().single()) as any).id
      }
      const ls = lineas.filter((l) => l.presente).map((l) => ({ parte_id: parteId, empleado_id: l.empleado_id, horas_normales: Number(l.horas_normales), horas_extra: Number(l.horas_extra), tarea: l.tarea || null }))
      if (ls.length) ok(await sb.from('parte_lineas').insert(ls))
      const ps = perdidas.filter((p) => Number(p.horas_hombre) > 0).map((p) => ({ parte_id: parteId, causa: p.causa, responsable: p.responsable, horas_hombre: Number(p.horas_hombre), descripcion: p.descripcion || null }))
      if (ps.length) ok(await sb.from('parte_perdidas').insert(ps))
      nav('/partes')
    } catch (e) {
      setErr((e as Error).message)
    }
  }

  const cerrar = async () => {
    try {
      ok(await sb.rpc('cerrar_parte', { p_parte: parte.id }))
      nav('/partes')
    } catch (e) {
      setErr((e as Error).message)
    }
  }

  if (!listo) return <Cargando error={err} />
  const presentes = lineas.filter((l) => l.presente)
  const hh = presentes.reduce((s, l) => s + Number(l.horas_normales) + Number(l.horas_extra), 0)
  const hhPerd = perdidas.reduce((s, p) => s + Number(p.horas_hombre || 0), 0)
  const uomEnObra = presentes.filter((l) => l.convenio === 'UOM')

  return (
    <form onSubmit={guardar}>
      <div className="titulo-obra">
        <h1>{id ? 'Parte diario' : 'Cargar parte diario'}</h1>
        {parte.estado && <Estado v={parte.estado} />}
      </div>
      {id && <p className="muted">Cargado el {fechaHora(parte.cargado_en)}{parte.cerrado_en && ` · cerrado el ${fechaHora(parte.cerrado_en)}`}</p>}
      {soloLectura && <Aviso>Parte cerrado: no se puede modificar.</Aviso>}
      <fieldset disabled={soloLectura}>
        <div className="form-grid">
          <label>Obra
            <select required value={parte.obra_id ?? ''} onChange={(e) => elegirObra(Number(e.target.value))} disabled={!!id}>
              <option value="">Elegir…</option>
              {obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}
            </select>
          </label>
          <label>Fecha real de trabajo<input type="date" required value={parte.fecha} max={hoy()} onChange={(e) => setParte({ ...parte, fecha: e.target.value })} /></label>
          <label>Clima
            <select value={parte.clima ?? ''} onChange={(e) => setParte({ ...parte, clima: e.target.value })}>
              {['Bueno', 'Nublado', 'Lluvia', 'Viento fuerte', 'Calor extremo'].map((c) => <option key={c}>{c}</option>)}
            </select>
          </label>
          <label>Kg montados en el día<input type="number" min={0} value={parte.kg_montados} onChange={(e) => setParte({ ...parte, kg_montados: e.target.value })} /></label>
          <label className="span">Tareas del día<input value={parte.tareas ?? ''} onChange={(e) => setParte({ ...parte, tareas: e.target.value })} placeholder="Montaje de pórticos ejes 5 a 7…" /></label>
          <label className="span">Novedades<textarea rows={2} value={parte.novedades ?? ''} onChange={(e) => setParte({ ...parte, novedades: e.target.value })} placeholder="Lo que mandaron por WhatsApp: faltantes, visitas, incidentes…" /></label>
        </div>

        {parte.obra_id && (
          <>
            <h2>Personal ({presentes.length} presentes · {hh} HH)</h2>
            <table>
              <thead><tr><th>Presente</th><th>Empleado</th><th>Convenio</th><th>Horas normales</th><th>Horas extra</th><th>Tarea</th></tr></thead>
              <tbody>
                {lineas.map((l, i) => (
                  <tr key={l.empleado_id} className={l.presente ? '' : 'ausente'}>
                    <td><input type="checkbox" checked={l.presente} onChange={(e) => setL(i, 'presente', e.target.checked)} /></td>
                    <td>{l.nombre}</td>
                    <td className={l.convenio === 'UOM' ? 'amarillo' : ''}>{l.convenio}</td>
                    <td><input className="corto" type="number" step="0.5" min={0} value={l.horas_normales} onChange={(e) => setL(i, 'horas_normales', e.target.value)} /></td>
                    <td><input className="corto" type="number" step="0.5" min={0} value={l.horas_extra} onChange={(e) => setL(i, 'horas_extra', e.target.value)} /></td>
                    <td><input value={l.tarea} onChange={(e) => setL(i, 'tarea', e.target.value)} /></td>
                  </tr>
                ))}
              </tbody>
            </table>
            {uomEnObra.length > 0 && (
              <Aviso tipo="alerta">{uomEnObra.map((l) => l.nombre).join(', ')} es personal UOM de planta: trabajar en montaje puede cambiar su encuadre. Revisarlo con el asesor laboral.</Aviso>
            )}

            <h2>Horas improductivas ({hhPerd} HH)</h2>
            <p className="muted">Cargarlas el mismo día: reconstruidas a fin de mes siempre terminan en “clima” u “otros”.</p>
            <table>
              <thead><tr><th>Causa</th><th>Responsable</th><th>Horas-hombre</th><th>Detalle</th><th></th></tr></thead>
              <tbody>
                {perdidas.map((p, i) => (
                  <tr key={i}>
                    <td><select value={p.causa} onChange={(e) => setP(i, 'causa', e.target.value)}>{CAUSAS.map((c) => <option key={c} value={c}>{et(c)}</option>)}</select></td>
                    <td><select value={p.responsable} onChange={(e) => setP(i, 'responsable', e.target.value)}>{RESPONSABLES.map((c) => <option key={c} value={c}>{et(c)}</option>)}</select></td>
                    <td><input className="corto" type="number" step="0.5" min={0} value={p.horas_hombre} onChange={(e) => setP(i, 'horas_hombre', e.target.value)} /></td>
                    <td><input value={p.descripcion ?? ''} onChange={(e) => setP(i, 'descripcion', e.target.value)} /></td>
                    <td><button type="button" className="link" onClick={() => setPerdidas(perdidas.filter((_, j) => j !== i))}>Quitar</button></td>
                  </tr>
                ))}
              </tbody>
            </table>
            <button type="button" className="sec" onClick={() => setPerdidas([...perdidas, { causa: 'clima', responsable: 'externo', horas_hombre: 0, descripcion: '' }])}>Agregar pérdida</button>
            {hhPerd > hh && <Aviso tipo="error">Las horas improductivas superan las trabajadas.</Aviso>}
          </>
        )}
      </fieldset>
      {err && <div className="error">{err}</div>}
      <div className="barra-acciones">
        {!soloLectura && <button type="submit" disabled={!parte.obra_id}>Guardar parte</button>}
        {parte.id && parte.estado === 'borrador' && (
          <button type="button" className="sec" onClick={cerrar} disabled={parte.cargado_por === perfil?.id} title={parte.cargado_por === perfil?.id ? 'Lo cierra otra persona, no quien lo cargó' : ''}>
            Cerrar y aprobar parte
          </button>
        )}
        <button type="button" className="link" onClick={() => nav('/partes')}>Volver</button>
      </div>
      {parte.id && parte.estado === 'borrador' && parte.cargado_por === perfil?.id && <p className="muted">Lo cargaste vos: lo cierra otra persona (regla de control).</p>}
    </form>
  )
}
