import { Link, useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, fecha, n2, usd } from '../lib/format'
import { Cargando } from '../components/ui'
import { ESTADO_OC } from './Compras'

export default function OCImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const [oc, items, emp, prov] = await Promise.all([
      sb.from('v_ordenes_compra').select('*').eq('id', id).single().then(ok),
      sb.from('v_oc_items').select('*').eq('oc_id', id).order('id').then(ok),
      sb.from('empresa').select('*').single().then(ok),
      sb.from('ordenes_compra').select('proveedores(*)').eq('id', id).single().then(ok),
    ])
    return { oc, items, emp, prov: (prov as any).proveedores } as Record<string, any>
  }, [id])
  if (!data) return <Cargando error={error} />
  const { oc, items, emp, prov } = data
  const plata = (v: unknown) => (oc.moneda === 'USD' ? usd(v as number) : ars(v as number))

  return (
    <div className="hoja">
      <div className="no-print barra-acciones">
        <button onClick={() => window.print()}>Imprimir / guardar PDF</button> <Link to="/compras">Volver</Link>
      </div>
      {oc.estado === 'borrador' && <div className="aviso a-alerta">Borrador sin aprobar: no enviar al proveedor.</div>}
      <header className="hoja-head">
        <div>
          <h2>{emp.razon_social}</h2>
          <div>CUIT {emp.cuit}</div>
          <div>{emp.domicilio} · {emp.localidad}</div>
        </div>
        <div className="hoja-num">
          <div className="x">ORDEN DE COMPRA</div>
          <div>N° {String(oc.numero).padStart(5, '0')}</div>
          <div>Fecha {fecha(oc.fecha)}</div>
          <div className="small">{ESTADO_OC[oc.estado]}</div>
        </div>
      </header>
      <table className="hoja-datos">
        <tbody>
          <tr><td>Proveedor</td><td>{prov.razon_social}{prov.cuit ? ` · CUIT ${prov.cuit}` : ''}</td></tr>
          {(prov.contacto || prov.telefono || prov.email) && <tr><td>Contacto</td><td>{[prov.contacto, prov.telefono, prov.email].filter(Boolean).join(' · ')}</td></tr>}
          <tr><td>Entregar en</td><td>{oc.deposito ?? (oc.obra ? `Obra ${oc.obra}` : 'A coordinar')}</td></tr>
          <tr><td>Obra</td><td>{oc.obra ? `${oc.obra_codigo} · ${oc.obra}` : 'Stock general'}</td></tr>
          <tr><td>Fecha de entrega</td><td>{fecha(oc.fecha_entrega)}</td></tr>
          <tr><td>Condición de pago</td><td>{oc.condicion_pago ?? '—'}</td></tr>
          <tr><td>Moneda</td><td>{oc.moneda}{oc.tc ? ` · TC pactado ${n2(oc.tc)}` : ''}</td></tr>
        </tbody>
      </table>
      <table>
        <thead><tr><th>Código</th><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Precio unit.</th><th className="num">Subtotal</th></tr></thead>
        <tbody>
          {items.map((i: any) => <tr key={i.id}><td>{i.material_codigo ?? '—'}</td><td>{i.descripcion}</td><td className="num">{n2(i.cantidad)}</td><td>{i.unidad}</td><td className="num">{plata(i.precio_unitario)}</td><td className="num">{plata(Number(i.cantidad) * Number(i.precio_unitario))}</td></tr>)}
          <tr className="total"><td colSpan={5}>Total (sin IVA)</td><td className="num">{plata(oc.total)}</td></tr>
        </tbody>
      </table>
      {oc.observaciones && <p>Observaciones: {oc.observaciones}</p>}
      <p className="small">Indicar el N° de OC en el remito y en la factura. Mercadería sujeta a control en la recepción.</p>
      <div className="firmas">
        <div>Emitió: {oc.creada_por_nombre ?? ''}</div>
        <div>Aprobó: {oc.aprobada_por_nombre ?? ''}</div>
      </div>
    </div>
  )
}
