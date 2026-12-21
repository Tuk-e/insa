import { useEffect, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { hoy } from '../lib/format'

type Item = { marca: string; descripcion: string; cantidad: number; unidad: string; kg: number; material_id?: string }

export default function RemitoForm() {
  const nav = useNavigate()
  const [obras, setObras] = useState<any[]>([])
  const [depositos, setDepositos] = useState<any[]>([])
  const [ordenes, setOrdenes] = useState<any[]>([])
  const [piezas, setPiezas] = useState<any[]>([])
  const [mats, setMats] = useState<any[]>([])
  const [stock, setStock] = useState<any[]>([])
  const [r, setR] = useState<any>({ fecha: hoy(), tipo: 'interno' })
  const [items, setItems] = useState<Item[]>([{ marca: '', descripcion: '', cantidad: 1, unidad: 'u', kg: 0 }])
  const [err, setErr] = useState<string | null>(null)

  useEffect(() => {
    Promise.all([
      sb.from('obras').select('id,codigo,nombre').in('estado', ['adjudicada', 'en_curso']).order('codigo').then(ok),
      sb.from('depositos').select('*').in('tipo', ['planta', 'central']).order('tipo', { ascending: false }).then(ok),
      sb.from('materiales').select('*').eq('activo', true).order('codigo').then(ok),
      sb.from('v_stock').select('deposito_id,material_id,cantidad').then(ok),
    ]).then(([o, d, m, st]) => {
      setObras(o as any[])
      setDepositos(d as any[])
      setMats(m as any[])
      setStock(st as any[])
      setR((x: any) => ({ ...x, origen_id: (d as any[])[0]?.id }))
    })
  }, [])

  const elegirObra = async (obraId: number) => {
    setR({ ...r, obra_id: obraId })
    const [o, p] = await Promise.all([
      sb.from('ordenes').select('id,numero,descripcion').eq('obra_id', obraId).order('numero').then(ok),
      sb.from('piezas').select('*').eq('obra_id', obraId).eq('estado', 'terminada').order('codigo').then(ok),
    ])
    setOrdenes(o as any[])
    setPiezas(p as any[])
  }
  const agregarPiezas = () => {
    const nuevas = piezas.map((p) => ({ marca: p.codigo, descripcion: `${p.descripcion ?? ''} ${p.perfil ?? ''}`.trim(), cantidad: 1, unidad: 'u', kg: Number(p.kg_reales ?? p.kg_teoricos ?? 0) }))
    setItems([...items.filter((i) => i.descripcion), ...nuevas])
  }
  const hay = (matId?: string) => stock.find((s) => String(s.material_id) === String(matId) && s.deposito_id === r.origen_id)?.cantidad ?? 0
  const setI = (i: number, k: keyof Item, v: any) => setItems(items.map((x, j) => {
    if (j !== i) return x
    const n = { ...x, [k]: v }
    if (k === 'material_id' || k === 'cantidad') {
      const m = mats.find((y) => String(y.id) === String(n.material_id))
      if (m && k === 'material_id') Object.assign(n, { marca: m.codigo, descripcion: m.descripcion + (m.calidad ? ` ${m.calidad}` : ''), unidad: m.unidad })
      if (m?.kg_por_unidad) n.kg = Math.round(Number(n.cantidad || 0) * Number(m.kg_por_unidad))
    }
    return n
  }))

  const guardar = async (e: React.FormEvent) => {
    e.preventDefault()
    setErr(null)
    const its = items.filter((i) => i.descripcion)
    if (!its.length) return setErr('El remito no tiene ítems.')
    try {
      // La base descuenta el material del depósito de origen, lo pasa al de la obra y despacha las piezas, todo junto
      const id = ok(await sb.rpc('emitir_remito', { p: { ...r, items: its.map((i) => ({ ...i, material_id: i.material_id ? Number(i.material_id) : null, cantidad: Number(i.cantidad), kg: Number(i.kg) })) } })) as number
      nav(`/remitos/${id}/imprimir`)
    } catch (e) {
      setErr((e as Error).message)
    }
  }
  const kg = items.reduce((s, i) => s + Number(i.kg || 0), 0)

  return (
    <form onSubmit={guardar}>
      <h1>Nuevo remito / entrega de mercadería</h1>
      <div className="form-grid">
        <label>Obra destino<select required onChange={(e) => elegirObra(Number(e.target.value))}><option value="">Elegir…</option>{obras.map((o) => <option key={o.id} value={o.id}>{o.codigo} · {o.nombre}</option>)}</select></label>
        <label>Origen<select value={r.origen_id ?? ''} onChange={(e) => setR({ ...r, origen_id: Number(e.target.value) })}>{depositos.map((d) => <option key={d.id} value={d.id}>{d.nombre}</option>)}</select></label>
        <label>Fecha<input type="date" value={r.fecha} onChange={(e) => setR({ ...r, fecha: e.target.value })} /></label>
        <label>Orden<select onChange={(e) => setR({ ...r, orden_id: Number(e.target.value) || null })}><option value="">—</option>{ordenes.map((o) => <option key={o.id} value={o.id}>{o.numero} · {o.descripcion}</option>)}</select></label>
        <label>Entregado a (persona)<input onChange={(e) => setR({ ...r, destinatario: e.target.value || null })} placeholder="Líder, capataz o chofer que recibe" /></label>
        <label>N° remito legal<input onChange={(e) => setR({ ...r, nro_remito_legal: e.target.value || null })} placeholder="se puede cargar después" /></label>
        <label>N° COT<input onChange={(e) => setR({ ...r, nro_cot: e.target.value || null })} placeholder="se puede cargar después" /></label>
        <label className="span2">Observaciones<input onChange={(e) => setR({ ...r, observaciones: e.target.value || null })} /></label>
      </div>
      <h2>Detalle ({items.filter((i) => i.descripcion).length} ítems · {kg.toLocaleString('es-AR')} kg)</h2>
      {piezas.length > 0 && <p><button type="button" className="sec" onClick={agregarPiezas}>Agregar las {piezas.length} piezas terminadas de la obra</button></p>}
      <table>
        <thead><tr><th>Material de stock</th><th>Marca / código</th><th>Descripción</th><th>Cantidad</th><th>Unidad</th><th>Kg</th><th></th></tr></thead>
        <tbody>
          {items.map((i, k) => (
            <tr key={k}>
              <td><select value={i.material_id ?? ''} onChange={(e) => setI(k, 'material_id', e.target.value)}><option value="">— pieza u otro —</option>{mats.map((m) => <option key={m.id} value={m.id}>{m.codigo} (hay {Number(hay(m.id)).toLocaleString('es-AR')})</option>)}</select></td>
              <td><input value={i.marca} onChange={(e) => setI(k, 'marca', e.target.value)} /></td>
              <td><input value={i.descripcion} onChange={(e) => setI(k, 'descripcion', e.target.value)} /></td>
              <td><input className="corto" type="number" step="0.01" value={i.cantidad} onChange={(e) => setI(k, 'cantidad', e.target.value)} /></td>
              <td><select value={i.unidad} onChange={(e) => setI(k, 'unidad', e.target.value)}>{['u', 'kg', 'm', 'm²', 'l', 'caja'].map((u) => <option key={u}>{u}</option>)}</select></td>
              <td><input className="corto" type="number" step="0.1" value={i.kg} onChange={(e) => setI(k, 'kg', e.target.value)} /></td>
              <td><button type="button" className="link" onClick={() => setItems(items.filter((_, j) => j !== k))}>Quitar</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      <button type="button" className="sec" onClick={() => setItems([...items, { marca: '', descripcion: '', cantidad: 1, unidad: 'u', kg: 0 }])}>Agregar ítem</button>
      <p className="muted nota">Si el ítem es material de stock, sale del depósito de origen y entra al depósito de la obra (y se imputa a la obra). Si la marca es el código de una pieza terminada, la pieza pasa a despachada.</p>
      {err && <div className="error">{err}</div>}
      <div className="barra-acciones"><button type="submit" disabled={!r.obra_id}>Emitir remito</button> <button type="button" className="link" onClick={() => nav('/remitos')}>Cancelar</button></div>
    </form>
  )
}
