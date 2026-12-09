import { useCallback, useEffect, useState } from 'react'

// Tiny data hook: runs an async loader, exposes data/error/reload
// With a cache name, the last result for the same deps shows at once (this session, and from the
// device's storage on the next launch) while a fresh copy loads behind it.
const memo = new Map<string, unknown>()
const ck = (name: string, deps: unknown[]) => `abaya:c:${name}:${JSON.stringify(deps)}`
function cached<T>(key: string): T | null {
  if (memo.has(key)) return memo.get(key) as T
  try { const v = localStorage.getItem(key); if (v) { const d = JSON.parse(v) as T; memo.set(key, d); return d } } catch { /* none */ }
  return null
}
function keep(key: string, v: unknown) {
  memo.set(key, v)
  try { localStorage.setItem(key, JSON.stringify(v)) } catch { try { Object.keys(localStorage).filter((k) => k.startsWith('abaya:c:')).forEach((k) => localStorage.removeItem(k)) } catch { /* full */ } }
}

export function useLoad<T>(loader: () => Promise<T>, deps: unknown[] = [], cache?: string) {
  const key = cache ? ck(cache, deps) : ''
  const [data, setData] = useState<T | null>(() => (key ? cached<T>(key) : null))
  const [error, setError] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  // eslint-disable-next-line react-hooks/exhaustive-deps
  const run = useCallback(loader, deps)
  const reload = useCallback(async () => {
    setLoading(true)
    if (key) { const c = cached<T>(key); if (c !== null) setData(c) }
    try { const v = await run(); setData(v); setError(null); if (key) keep(key, v) } catch (e) { setError(e instanceof Error ? e.message : String(e)) }
    setLoading(false)
  }, [run, key])
  useEffect(() => { reload() }, [reload])
  return { data, error, loading, reload, setData }
}

export function must<T>(r: { data: T | null; error: { message: string } | null }): NonNullable<T> {
  if (r.error) throw new Error(r.error.message)
  return r.data as NonNullable<T>
}
