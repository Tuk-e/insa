import { useParams } from 'react-router-dom'
import { sb, ok } from '../lib/supabase'
import { useCarga } from '../lib/hooks'
import { n0, n2 } from '../lib/format'
import { Cargando } from '../components/ui'
import { Hoja } from '../components/Hoja'

export default function RemitoImprimir() {
  const { id } = useParams()
  const { data, error } = useCarga(async () => {
    const [r, items, obra] = await Promise.all([
      sb.from('v_remitos').select('*').eq('id', id).single().then(ok),
      sb.from('remito_items').select('*, materiales(codigo)').eq('remito_id', id).order('id').then(ok),
      sb.from('remitos').select('destinatario, obras(nombre, localidad, provincia, clientes(razon_social)), carga:cargado_por(nombre)').eq('id', id).single().then(ok),
    ])
    return { r, items, obra } as Record<string, any>
  }, [id])
  if (!data) return <Cargando error={error} />
  const { r, items, obra } = data
  const kg = items.reduce((s: number, i: any) => s + Number(i.kg), 0)
  return (
    <Hoja doc={{ tipo: 'remito', id: r.id }} titulo="REMITO INTERNO / ENTREGA DE MERCADERÍA" numero={r.numero} fechaDoc={r.fecha}
      leyenda="Documento interno · NO es el remito legal ni reemplaza el COT"
      aviso={r.estado === 'anulado' ? <div className="aviso a-error">ANULADO</div> : undefined}
      datos={[
        ['Obra', `${r.obra_codigo} · ${obra.obras.nombre} (${obra.obras.localidad}, ${obra.obras.provincia})`],
        ['Cliente', obra.obras.clientes?.razon_social],
        ['Entregado a', obra.destinatario],
        ['Origen', r.origen],
        ['Orden de trabajo', r.orden_numero],
        ['Remito legal N°', r.nro_remito_legal ?? '________________'],
        ['COT N°', r.requiere_cot ? (r.nro_cot ?? '________________') : 'No requiere'],
        ['Guía de transporte', r.guia_numero ? `N° ${r.guia_numero}` : null],
        ['Observaciones', r.observaciones],
      ]}
      firmas={[{ rol: 'Despachó', nombre: obra.carga?.nombre }, { rol: 'Transportista / chofer' }, { rol: 'Recibió conforme', nombre: obra.destinatario, nota: 'Indicar faltantes o daños' }]}>
      <table>
        <thead><tr><th>Marca / código</th><th>Descripción</th><th className="num">Cantidad</th><th>Unidad</th><th className="num">Kg</th></tr></thead>
        <tbody>
          {items.map((i: any) => <tr key={i.id}><td>{i.marca ?? i.materiales?.codigo ?? ''}</td><td>{i.descripcion}</td><td className="num">{n2(i.cantidad)}</td><td>{i.unidad}</td><td className="num">{n0(i.kg)}</td></tr>)}
          <tr className="total"><td colSpan={4}>Total</td><td className="num">{n0(kg)}</td></tr>
        </tbody>
      </table>
    </Hoja>
  )
}
