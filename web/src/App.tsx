import { NavLink, Navigate, Route, Routes } from 'react-router-dom'
import { useAuth } from './lib/auth'
import { et } from './lib/format'
import Login from './pages/Login'
import Tablero from './pages/Tablero'
import Obras from './pages/Obras'
import ObraDetalle from './pages/ObraDetalle'
import Partes from './pages/Partes'
import ParteForm from './pages/ParteForm'
import Caja from './pages/Caja'
import Remitos from './pages/Remitos'
import RemitoForm from './pages/RemitoForm'
import RemitoImprimir from './pages/RemitoImprimir'
import Guias from './pages/Guias'
import Piezas from './pages/Piezas'
import PiezaFicha from './pages/PiezaFicha'
import Reportes from './pages/Reportes'
import Presupuestador from './pages/Presupuestador'
import Configuracion from './pages/Configuracion'
import Personal from './pages/Personal'
import Vales from './pages/Vales'
import Stock from './pages/Stock'
import Equipos from './pages/Equipos'
import Compras from './pages/Compras'
import OCImprimir from './pages/OCImprimir'
import { CajaImprimir, GuiaImprimir, ParteImprimir, RecepcionImprimir, StockImprimir, ValeImprimir } from './pages/Imprimir'

// El menú agrupa por área; Stock reúne existencias, compras, entregas y transporte
type Item = [string, string] | { grupo: string; items: [string, string][] }
const MENU: Item[] = [
  ['/', 'Tablero'],
  ['/obras', 'Obras'],
  ['/partes', 'Parte diario'],
  ['/caja', 'Caja chica'],
  ['/personal', 'Personal'],
  { grupo: 'Producción', items: [['/vales', 'Vales de producción'], ['/piezas', 'Piezas y QR']] },
  { grupo: 'Stock', items: [['/stock', 'Existencias'], ['/compras', 'Compras'], ['/remitos', 'Remitos y entregas'], ['/guias', 'Guías de transporte']] },
  ['/equipos', 'Vehículos y equipos'],
  ['/presupuestador', 'Presupuestador'],
  ['/reportes', 'Reportes'],
  ['/config', 'Configuración'],
]

export default function App() {
  const { session, perfil, listo, salir } = useAuth()
  if (!listo) return <div className="centro muted">Cargando…</div>
  if (!session) return <Login />
  if (!perfil || !perfil.activo)
    return (
      <div className="centro">
        <div className="login-box">
          <h1>INSA</h1>
          <p>Tu usuario ({session.user.email}) no está dado de alta en el sistema de gestión de INSA.</p>
          <p className="muted">Pedí el alta a Administración.</p>
          <button onClick={salir}>Salir</button>
        </div>
      </div>
    )

  return (
    <div className="app">
      <aside className="menu no-print">
        <div className="marca">
          <strong>INSA</strong>
          <span>Gestión de obras</span>
        </div>
        <nav>
          {MENU.map((m) =>
            Array.isArray(m) ? (
              <NavLink key={m[0]} to={m[0]} end={m[0] === '/'}>
                {m[1]}
              </NavLink>
            ) : (
              <div key={m.grupo} className="grupo-menu">
                <div className="grupo">{m.grupo}</div>
                {m.items.map(([to, label]) => (
                  <NavLink key={to} to={to} className="hijo">
                    {label}
                  </NavLink>
                ))}
              </div>
            ),
          )}
        </nav>
        <div className="usuario">
          <div>{perfil.nombre}</div>
          <div className="muted">{perfil.roles.map(et).join(' · ')}</div>
          <button className="link" onClick={salir}>
            Salir
          </button>
        </div>
        <div className="demo-tag">DEMO · datos ficticios</div>
      </aside>
      <main className="contenido">
        <Routes>
          <Route path="/" element={<Tablero />} />
          <Route path="/obras" element={<Obras />} />
          <Route path="/obras/:id" element={<ObraDetalle />} />
          <Route path="/partes" element={<Partes />} />
          <Route path="/partes/nuevo" element={<ParteForm />} />
          <Route path="/partes/:id" element={<ParteForm />} />
          <Route path="/caja" element={<Caja />} />
          <Route path="/remitos" element={<Remitos />} />
          <Route path="/remitos/nuevo" element={<RemitoForm />} />
          <Route path="/remitos/:id/imprimir" element={<RemitoImprimir />} />
          <Route path="/guias" element={<Guias />} />
          <Route path="/piezas" element={<Piezas />} />
          <Route path="/pieza/:codigo" element={<PiezaFicha />} />
          <Route path="/presupuestador" element={<Presupuestador />} />
          <Route path="/reportes" element={<Reportes />} />
          <Route path="/config" element={<Configuracion />} />
          <Route path="/personal" element={<Personal />} />
          <Route path="/vales" element={<Vales />} />
          <Route path="/stock" element={<Stock />} />
          <Route path="/equipos" element={<Equipos />} />
          <Route path="/compras" element={<Compras />} />
          <Route path="/compras/:id/imprimir" element={<OCImprimir />} />
          <Route path="/partes/:id/imprimir" element={<ParteImprimir />} />
          <Route path="/caja/:id/imprimir" element={<CajaImprimir />} />
          <Route path="/vales/:id/imprimir" element={<ValeImprimir />} />
          <Route path="/guias/:id/imprimir" element={<GuiaImprimir />} />
          <Route path="/recepciones/:id/imprimir" element={<RecepcionImprimir />} />
          <Route path="/stock/:id/imprimir" element={<StockImprimir />} />
          <Route path="*" element={<Navigate to="/" />} />
        </Routes>
      </main>
    </div>
  )
}
