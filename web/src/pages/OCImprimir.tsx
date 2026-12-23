import { useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { ars, fecha, n2, usd } from '../lib/format'
import { Cargando } from '../components/ui'
import { Hoja } from '../components/Hoja'
import { ESTADO_OC } from './Compras'

export default function OCImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const [oc, items, prov] = await Promise.all([
      sb.from('v_ordenes_compra').select('*').eq('id', id).single().then(ok),
      sb.from('v_oc_items').select('*').eq('oc_id', id).order('id').then(ok),
      sb.from('ordenes_compra').select('proveedores(*)').eq('id', id).single().then(ok),
    ])
    return { oc, items, prov: (prov as any).proveedores } as Record<string, any>
  }, [id])
  if (!data) return <Cargando error={error} />
  const { oc, items, prov } = data
  const plata = (v: unknown) => (oc.moneda === 'USD' ? usd(v as number) : ars(v as number))
  return (
    <Hoja doc={{ tipo: 'oc', id: oc.id }} titulo="ORDEN DE COMPRA" numero={String(oc.numero).padStart(5, '0')} fechaDoc={oc.fecha} leyenda={ESTADO_OC[oc.estado]}
      aviso={oc.estado === 'borrador' ? <div className="aviso a-alerta">Borrador sin aprobar: no enviar al proveedor.</div> : oc.estado === 'anulada' ? <div className="aviso a-error">ANULADA</div> : undefined}
      datos={[
        ['Proveedor', `${prov.razon_social}${prov.cuit ? ` · CUIT ${prov.cuit}` : ''}`],
        ['Contacto', [prov.contacto, prov.telefono, prov.email].filter(Boolean).join(' · ')],
        ['Entregar en', oc.deposito ?? (oc.obra ? `Obra ${oc.obra}` : 'A coordinar')],
        ['Obra', oc.obra ? `${oc.obra_codigo} · ${oc.obra}` : 'Stock general'],
        ['Fecha de entrega', fecha(oc.fecha_entrega)],
        ['Condición de pago', oc.condicion_pago],
        ['Moneda', `${oc.moneda}${oc.tc ? ` · TC pactado ${n2(oc.tc)}` : ''}`],
        ['Observaciones', oc.observaciones],
      ]}
      pie={<p className="small">Indicar el N° de OC en el remito y en la factura. Mercadería sujeta a control en la recepción.</p>}
      firmas={[{ rol: 'Emitió', nombre: oc.creada_por_nombre }, { rol: 'Aprobó', nombre: oc.aprobada_por_nombre }, { rol: 'Conformidad del proveedor' }]}>
      <table>
        <thead><tr><th>Código</th><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Precio unit.</th><th className="num">Subtotal</th></tr></thead>
        <tbody>
          {items.map((i: any) => <tr key={i.id}><td>{i.material_codigo ?? '—'}</td><td>{i.descripcion}</td><td className="num">{n2(i.cantidad)}</td><td>{i.unidad}</td><td className="num">{plata(i.precio_unitario)}</td><td className="num">{plata(Number(i.cantidad) * Number(i.precio_unitario))}</td></tr>)}
          <tr className="total"><td colSpan={5}>Total (sin IVA)</td><td className="num">{plata(oc.total)}</td></tr>
        </tbody>
      </table>
    </Hoja>
  )
}
