import { useState } from 'react'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, fecha, hoy, n2 } from '../lib/format'
import { Cargando, Seccion } from '../components/ui'
import { costoKm } from './Guias'

export default function Configuracion() {
  const { data, error, recargar } = useCarga(async () => {
    const [param, veh, tc, emp] = await Promise.all([
      sb.from('parametros').select('*').order('clave').then(ok),
      sb.from('vehiculos').select('*').order('patente').then(ok),
      sb.from('tipos_cambio').select('*').order('fecha', { ascending: false }).limit(5).then(ok),
      sb.from('empresa').select('*').single().then(ok),
    ])
    return { param, veh, tc, emp } as Record<string, any>
  })
  const [nuevoTc, setNuevoTc] = useState({ fecha: hoy(), usd_ars: '' })
  if (!data) return <Cargando error={error} />

  const guardar = async (tabla: string, filtro: Record<string, any>, cambios: Record<string, any>) => {
    try {
      let q: any = sb.from(tabla).update(cambios)
      for (const [k, v] of Object.entries(filtro)) q = q.eq(k, v)
      ok(await q)
      recargar()
    } catch (e) { alert((e as Error).message) }
  }

  return (
    <>
      <h1>Configuración</h1>
      <Seccion titulo="Empresa">
        <p>{data.emp.razon_social} · CUIT {data.emp.cuit} · {data.emp.domicilio}, {data.emp.localidad}</p>
      </Seccion>
      <Seccion titulo="Parámetros de costo">
        <table>
          <tbody>
            {data.param.map((p: any) => (
              <tr key={p.clave}>
                <td>{p.descripcion}</td>
                <td><input className="corto" type="number" step="0.1" defaultValue={p.valor} onBlur={(e) => Number(e.target.value) !== Number(p.valor) && guardar('parametros', { clave: p.clave }, { valor: Number(e.target.value) })} /> %</td>
              </tr>
            ))}
          </tbody>
        </table>
      </Seccion>
      <Seccion titulo="Vehículos propios · costo estándar por km">
        <table>
          <thead><tr><th>Patente</th><th>Vehículo</th><th className="num">Capacidad kg</th><th>Fijo mensual (seguro, mant., cubiertas, amort.)</th><th>Km mensuales</th><th>Consumo l/100 km</th><th>Precio gasoil</th><th className="num">Costo por km</th></tr></thead>
          <tbody>
            {data.veh.map((v: any) => (
              <tr key={v.id}>
                <td>{v.patente}</td><td>{v.descripcion}</td><td className="num">{v.capacidad_kg}</td>
                {(['costo_fijo_mensual', 'km_mensuales', 'consumo_l_100km', 'precio_combustible'] as const).map((k) => (
                  <td key={k}><input className="medio" type="number" defaultValue={v[k]} onBlur={(e) => Number(e.target.value) !== Number(v[k]) && guardar('vehiculos', { id: v.id }, { [k]: Number(e.target.value) })} /></td>
                ))}
                <td className="num"><strong>{ars(costoKm(v))}</strong></td>
              </tr>
            ))}
          </tbody>
        </table>
        <p className="muted nota">Actualizar cada mes. El costo del chofer (jornal + cargas) se carga por viaje en la guía. Control de razonabilidad: comparar el $/t·km resultante con una tarifa de referencia de mercado.</p>
      </Seccion>
      <Seccion titulo="Tipo de cambio de referencia">
        <table>
          <tbody>{data.tc.map((t: any) => <tr key={t.fecha}><td>{fecha(t.fecha)}</td><td className="num">{n2(t.usd_ars)}</td><td className="muted">{t.fuente}</td></tr>)}</tbody>
        </table>
        <form className="form-grid" onSubmit={async (e) => {
          e.preventDefault()
          try {
            ok(await sb.from('tipos_cambio').upsert({ fecha: nuevoTc.fecha, usd_ars: Number(nuevoTc.usd_ars) }))
            setNuevoTc({ fecha: hoy(), usd_ars: '' })
            recargar()
          } catch (er) { alert((er as Error).message) }
        }}>
          <label>Fecha<input type="date" value={nuevoTc.fecha} onChange={(e) => setNuevoTc({ ...nuevoTc, fecha: e.target.value })} /></label>
          <label>USD → ARS<input type="number" step="0.01" required value={nuevoTc.usd_ars} onChange={(e) => setNuevoTc({ ...nuevoTc, usd_ars: e.target.value })} /></label>
          <div><button type="submit">Cargar</button></div>
        </form>
      </Seccion>
    </>
  )
}
