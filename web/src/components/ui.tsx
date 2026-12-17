import type { ReactNode } from 'react'
import { et } from '../lib/format'

export function Semaforo({ color, titulo }: { color: string; titulo?: string }) {
  return <span className={`semaforo s-${color}`} title={titulo} />
}

export function Estado({ v }: { v: string }) {
  return <span className={`chip c-${v}`}>{et(v)}</span>
}

export function Kpi({ label, valor, sub, tono }: { label: string; valor: ReactNode; sub?: ReactNode; tono?: string }) {
  return (
    <div className={`kpi ${tono ? 'k-' + tono : ''}`}>
      <div className="kpi-label">{label}</div>
      <div className="kpi-valor">{valor}</div>
      {sub && <div className="kpi-sub">{sub}</div>}
    </div>
  )
}

export function Cargando({ error }: { error?: string | null }) {
  if (error) return <div className="error">{error}</div>
  return <div className="muted">Cargando…</div>
}

export function Seccion({ titulo, acciones, children }: { titulo: string; acciones?: ReactNode; children: ReactNode }) {
  return (
    <section className="seccion">
      <div className="seccion-head">
        <h2>{titulo}</h2>
        <div className="acciones">{acciones}</div>
      </div>
      {children}
    </section>
  )
}

export function Aviso({ tipo = 'info', children }: { tipo?: 'info' | 'alerta' | 'error' | 'ok'; children: ReactNode }) {
  return <div className={`aviso a-${tipo}`}>{children}</div>
}

/** Barra de avance real contra planificado */
export function Barra({ real, plan }: { real: number; plan?: number }) {
  return (
    <div className="barra" title={`Real ${real}%${plan !== undefined ? ` · Plan ${plan}%` : ''}`}>
      <div className="barra-real" style={{ width: `${Math.min(real, 100)}%` }} />
      {plan !== undefined && <div className="barra-plan" style={{ left: `${Math.min(plan, 100)}%` }} />}
    </div>
  )
}
