import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars } from '../lib/format'
import { Aviso, Cargando, Seccion } from '../components/ui'

const VACIO = { legajo: '', nombre: '', convenio: 'UOCRA', categoria: '', valor_hora: '', lider_cuadrilla: false, obra_id: '', activo: true }

export default function Personal() {
  const [edit, setEdit] = useState<any | null>(null)
  const [verInactivos, setVerInactivos] = useState(false)
  const { data, error, recargar } = useCarga(async () => {
    const [emps, obras, cajas] = await Promise.all([
      sb.from('empleados').select('*, obras(codigo)').order('convenio').order('legajo').then(ok),
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
      sb.from('cajas').select('empleado_id, fondo_fijo').then(ok),
    ])
    return { emps: emps as any[], obras: obras as any[], cajas: cajas as any[] }
  })
  if (!data) return <Cargando error={error} />
  const caja = (id: number) => data.cajas.find((c) => c.empleado_id === id)
  const lista = data.emps.filter((e) => verInactivos || e.activo)

  const abrirCaja = async (e: any) => {
    const monto = prompt(`Fondo fijo de caja chica para ${e.nombre} (en pesos)`, '600000')
    if (!monto) return
    try {
      ok(await sb.from('cajas').insert({ empleado_id: e.id, fondo_fijo: Number(monto) }))
      recargar()
    } catch (er) { alert((er as Error).message) }
  }

  return (
    <>
      <h1>Personal</h1>
      <Seccion
        titulo={`Empleados (${lista.length})`}
        acciones={
          <>
            <label className="check"><input type="checkbox" checked={verInactivos} onChange={(e) => setVerInactivos(e.target.checked)} /> Ver dados de baja</label>
            <button onClick={() => setEdit({ ...VACIO })}>Nuevo empleado</button>
          </>
        }
      >
        {edit && <FormEmpleado inicial={edit} obras={data.obras} onListo={() => { setEdit(null); recargar() }} onCancelar={() => setEdit(null)} />}
        <table>
          <thead><tr><th>Legajo</th><th>Nombre</th><th>Convenio</th><th>Categoría</th><th className="num">Valor hora</th><th>Obra</th><th>Caja chica</th><th></th></tr></thead>
          <tbody>
            {lista.map((e) => (
              <tr key={e.id} className={e.activo ? '' : 'ausente'}>
                <td>{e.legajo}</td>
                <td>{e.nombre}{e.lider_cuadrilla && <span className="badge" style={{ marginLeft: 6 }}>Líder</span>}</td>
                <td>{e.convenio}</td>
                <td>{e.categoria}</td>
                <td className="num">{ars(e.valor_hora)}</td>
                <td>{e.obras?.codigo ?? (e.convenio === 'UOM' ? 'Planta' : '—')}</td>
                <td>{caja(e.id) ? `Fondo ${ars(caja(e.id).fondo_fijo)}` : e.lider_cuadrilla && e.activo ? <button className="link" onClick={() => abrirCaja(e)}>Abrir caja chica</button> : '—'}</td>
                <td><button className="link" onClick={() => setEdit({ ...e, obra_id: e.obra_id ?? '' })}>Editar</button></td>
              </tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">Fabricación se liquida por UOM y montaje por UOCRA. La baja no borra al empleado: conserva su historial de partes y jornales. Legajo operativo, no reemplaza el legajo legal del estudio contable.</p>
      </Seccion>
    </>
  )
}

function FormEmpleado({ inicial, obras, onListo, onCancelar }: { inicial: any; obras: any[]; onListo: () => void; onCancelar: () => void }) {
  const [f, setF] = useState<any>(inicial)
  const [err, setErr] = useState<string | null>(null)
  const set = (k: string) => (e: any) => setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value })
  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    const datos = {
      legajo: f.legajo.trim(), nombre: f.nombre.trim(), convenio: f.convenio, categoria: f.categoria.trim(),
      valor_hora: Number(f.valor_hora), lider_cuadrilla: f.lider_cuadrilla, obra_id: f.obra_id ? Number(f.obra_id) : null, activo: f.activo,
    }
    try {
      if (f.id) ok(await sb.from('empleados').update(datos).eq('id', f.id))
      else ok(await sb.from('empleados').insert(datos))
      onListo()
    } catch (er) {
      const m = (er as Error).message
      setErr(m.includes('empleados_legajo_key') ? 'Ya existe un empleado con ese legajo.' : m)
    }
  }
  return (
    <form className="form-grid" onSubmit={guardar}>
      <label>Legajo<input required value={f.legajo} onChange={set('legajo')} placeholder="M-106" /></label>
      <label className="span2">Nombre y apellido<input required value={f.nombre} onChange={set('nombre')} /></label>
      <label>Convenio<select value={f.convenio} onChange={set('convenio')}><option value="UOCRA">UOCRA (montaje)</option><option value="UOM">UOM (fabricación)</option></select></label>
      <label>Categoría<input required value={f.categoria} onChange={set('categoria')} placeholder="Oficial, Medio oficial, Ayudante…" /></label>
      <label>Valor hora ($)<input required type="number" step="0.01" min="0.01" value={f.valor_hora} onChange={set('valor_hora')} /></label>
      <label>Obra asignada<select value={f.obra_id} onChange={set('obra_id')}><option value="">— Planta / sin asignar —</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select></label>
      <label className="check"><input type="checkbox" checked={f.lider_cuadrilla} onChange={set('lider_cuadrilla')} /> Líder de cuadrilla</label>
      {f.id && <label className="check"><input type="checkbox" checked={f.activo} onChange={set('activo')} /> Activo</label>}
      {f.convenio === 'UOM' && f.obra_id && <Aviso tipo="alerta">Personal UOM asignado a una obra de montaje: revisar el encuadre con el asesor laboral.</Aviso>}
      {err && <div className="error span">{err}</div>}
      <div className="span"><button type="submit">{f.id ? 'Guardar cambios' : 'Dar de alta'}</button> <button type="button" className="link" onClick={onCancelar}>Cancelar</button></div>
    </form>
  )
}
