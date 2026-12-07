import { useEffect, useState } from 'react'
import { supabase } from '../lib/supabase'

/** Link to an agreement's signed scan in the private 'agreements' bucket (a one-hour link). */
export function SignedCopyLink({ path, className = 'btn secondary', label = 'View signed copy' }: { path: string; className?: string; label?: string }) {
  const [url, setUrl] = useState<string | null>(null)
  const [err, setErr] = useState(false)
  useEffect(() => {
    let live = true
    supabase.storage.from('agreements').createSignedUrl(path, 3600).then(({ data, error }) => { if (live) { setUrl(data?.signedUrl ?? null); setErr(!!error) } })
    return () => { live = false }
  }, [path])
  if (err) return <span className="err" style={{ fontSize: 13 }}>The signed copy couldn’t be opened.</span>
  return <a className={className} href={url ?? undefined} aria-disabled={!url} target="_blank" rel="noreferrer">{label}</a>
}
