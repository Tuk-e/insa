import { useCallback, useEffect, useState } from 'react'

/** Ejecuta una carga asíncrona y expone datos, error y recarga */
export function useCarga<T>(fn: () => Promise<T>, deps: unknown[] = []) {
  const [data, setData] = useState<T | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [cargando, setCargando] = useState(true)
  // eslint-disable-next-line react-hooks/exhaustive-deps
  const cargar = useCallback(fn, deps)
  const recargar = useCallback(async () => {
    setCargando(true)
    try {
      setData(await cargar())
      setError(null)
    } catch (e) {
      setError((e as Error).message)
    } finally {
      setCargando(false)
    }
  }, [cargar])
  useEffect(() => {
    recargar()
  }, [recargar])
  return { data, error, cargando, recargar }
}
