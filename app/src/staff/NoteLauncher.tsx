// Web: a round + button above Ask Claude on every staff page. It opens a small panel for adding a note
// (with optional photos) to a project, the same as "+ > Add note" in the phone app. Notes land in the
// project's Updates tab. On a project's own page, that project is already chosen.
import { useEffect, useRef, useState } from 'react'
import { Link, useLocation } from 'react-router-dom'
import { supabase } from '../lib/supabase'
import { useLoad, must } from '../lib/useQuery'
import Combobox, { sectorColor } from '../components/Combobox'
import './ask.css'

type P = { id: string; number: string; name: string; sector: string | null }

export function NoteLauncher({ me }: { me: string }) {
  const [open, setOpen] = useState(false)
  const loc = useLocation()
  const here = /^\/projects\/([0-9a-f-]{36})/i.exec(loc.pathname)?.[1] ?? ''
  useEffect(() => { if (!open) return; const k = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false) }; window.addEventListener('keydown', k); return () => window.removeEventListener('keydown', k) }, [open])
  return <>
    {open && <div className="ask-pop note-pop" role="dialog" aria-label="Add a project note">
      <div className="ask-pop-head"><strong>Project note</strong><button type="button" className="ask-x" onClick={() => setOpen(false)} aria-label="Close">×</button></div>
      <NoteForm me={me} here={here} onClose={() => setOpen(false)} />
    </div>}
    <button type="button" className={'ask-fab note-fab' + (open ? ' on' : '')} onClick={() => setOpen(!open)} aria-expanded={open} aria-label={open ? 'Close project note' : 'Add a project note'} title="Add a project note">
      <span className="ic xfade" data-show={open ? 'x' : 'plus'}>
        <span data-i="plus"><svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true"><path d="M12 5v14M5 12h14" /></svg></span>
        <span data-i="x"><svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" aria-hidden="true"><path d="M6 6l12 12M18 6L6 18" /></svg></span>
      </span></button>
  </>
}

function NoteForm({ me, here, onClose }: { me: string; here: string; onClose: () => void }) {
  const projects = useLoad(async () => must(await supabase.from('projects').select('id, number, name, sector').in('status', ['active', 'paused', 'proposal']).order('number', { ascending: false })) as P[], [], 'note-projects')
  const [pid, setPid] = useState(here); const [aud, setAud] = useState<'team' | 'client'>('team'); const [body, setBody] = useState('')
  const [files, setFiles] = useState<File[]>([]); const [err, setErr] = useState(''); const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState<P | null>(null)
  const ta = useRef<HTMLTextAreaElement>(null)
  useEffect(() => { if (here) ta.current?.focus() }, [here])
  const list = (projects.data ?? []).filter((p) => p.number !== 'OH')
  const save = async (e: React.FormEvent) => {
    e.preventDefault()
    if (!pid) return setErr('Choose a project.')
    if (!body.trim() && !files.length) return setErr('Write a note or attach a photo.')
    setBusy(true); setErr('')
    try {
      const paths: string[] = []
      for (const file of files) {
        const path = `${pid}/${crypto.randomUUID()}.${(file.name.split('.').pop() || 'jpg').toLowerCase()}`
        must(await supabase.storage.from('photos').upload(path, file, { contentType: file.type || undefined })); paths.push(path)
      }
      must(await supabase.from('updates').insert({ project_id: pid, author: me, kind: !body.trim() && paths.length ? 'photos' : 'memo', title: null, body: body.trim() || null,
        items: [], photo_paths: paths, visible_to_client: aud === 'client', notify: 'none' }))
      window.dispatchEvent(new CustomEvent('abaya:updates-changed', { detail: pid })) // an open Updates tab reloads
      setSaved(list.find((p) => p.id === pid) ?? null); setBody(''); setFiles([])
    } catch (e2) { setErr((e2 as Error).message) }
    setBusy(false)
  }
  if (saved) return <div className="note-body note-done">
    <svg className="note-check" width="44" height="44" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" role="img" aria-label="Saved"><circle cx="12" cy="12" r="9.5" /><path d="M7.5 12.5l3 3 6-6.5" /></svg>
    <p role="status"><strong>Note saved</strong> to {saved.number} · {saved.name}.</p>
    <div className="row" style={{ gap: 8, justifyContent: 'center' }}>
      <button type="button" className="btn" onClick={() => setSaved(null)}>Add another</button>
      <Link className="btn secondary" to={`/projects/${saved.id}`} state={{ tab: 'updates' }} onClick={onClose}>Open project</Link>
    </div>
  </div>
  return <form className="note-body stack" style={{ gap: 12 }} onSubmit={save}>
    <Combobox id="wn-p" label="Project" placeholder="Search projects" value={pid} onChange={setPid}
      options={list.map((p) => ({ value: p.id, chip: p.number, color: sectorColor(p.sector), label: p.name }))} />
    <div><label className="l" htmlFor="wn-a">Who can see it</label>
      <select id="wn-a" className="input" value={aud} onChange={(e) => setAud(e.target.value as 'team' | 'client')}><option value="team">Internal team only</option><option value="client">Team and client (shows in the client portal)</option></select></div>
    <div><label className="l" htmlFor="wn-b">Note</label>
      <textarea id="wn-b" ref={ta} className="input" rows={6} placeholder="Write a note" value={body} onChange={(e) => setBody(e.target.value)}
        onKeyDown={(e) => { if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) e.currentTarget.form?.requestSubmit() }} /></div>
    <label className="note-photo">{files.length ? `${files.length} photo${files.length === 1 ? '' : 's'} attached` : 'Attach photos'}
      <input type="file" accept="image/*" multiple hidden onChange={(e) => setFiles([...(e.target.files ?? [])])} /></label>
    {err && <p className="err" role="alert" style={{ margin: 0 }}>{err}</p>}
    <button type="submit" className="btn" disabled={busy}>{busy ? 'Saving…' : 'Save to project'}</button>
  </form>
}
