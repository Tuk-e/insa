import { NavLink } from 'react-router-dom'

/** Pestañas del módulo Stock: existencias, compras, entregas y transporte */
export const STOCK_TABS = [
  ['/stock', 'Existencias'],
  ['/compras', 'Compras'],
  ['/remitos', 'Remitos y entregas'],
  ['/guias', 'Guías de transporte'],
]

export default function StockNav() {
  return (
    <nav className="subnav no-print">
      {STOCK_TABS.map(([to, label]) => (
        <NavLink key={to} to={to} end={to === '/stock'}>{label}</NavLink>
      ))}
    </nav>
  )
}
