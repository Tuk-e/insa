import { createContext, useContext, useEffect, useState, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { sb } from './supabase'

export type Perfil = { id: string; nombre: string; roles: string[]; activo: boolean }
type Ctx = { session: Session | null; perfil: Perfil | null; listo: boolean; salir: () => Promise<void> }

const AuthCtx = createContext<Ctx>({ session: null, perfil: null, listo: false, salir: async () => {} })

export function AuthProvider({ children }: { children: ReactNode }) {
  const [session, setSession] = useState<Session | null>(null)
  const [perfil, setPerfil] = useState<Perfil | null>(null)
  const [listo, setListo] = useState(false)

  useEffect(() => {
    sb.auth.getSession().then(({ data }) => {
      setSession(data.session)
      if (!data.session) setListo(true)
    })
    const { data: sub } = sb.auth.onAuthStateChange((_e, s) => setSession(s))
    return () => sub.subscription.unsubscribe()
  }, [])

  useEffect(() => {
    if (!session) {
      setPerfil(null)
      return
    }
    sb.from('perfiles').select('*').eq('id', session.user.id).maybeSingle().then(({ data }) => {
      setPerfil(data as Perfil | null)
      setListo(true)
    })
  }, [session])

  const salir = async () => {
    await sb.auth.signOut()
  }
  return <AuthCtx.Provider value={{ session, perfil, listo, salir }}>{children}</AuthCtx.Provider>
}

export const useAuth = () => useContext(AuthCtx)
