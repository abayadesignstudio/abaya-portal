import { useEffect, useRef, useState } from 'react'
import { flushSync } from 'react-dom'
import { supabase, money, phaseLabel } from '../lib/supabase'
import { useLoad, must } from '../lib/useQuery'
import { useAuth } from '../lib/auth'
import { bigUpload } from '../lib/bigUpload'
import { useRubberBand } from '../lib/rubberBand'
import RowMenu from '../components/RowMenu'
import ModelUpload from './ModelUpload'
import RenderingsUpload from './RenderingsUpload'
import { fmtDate, uid, fileExt, DISCIPLINES, FILE_EXTS, type Drawing } from '../lib/projectContent'
import type { Phase, Inv } from './ProjectDetail'

/** Number of pages in a PDF (= sheets in a drawing set); null if it can't be read. */
async function pageCount(f: Blob): Promise<number | null> {
  try { const { PDFDocument } = await import('pdf-lib'); return (await PDFDocument.load(await f.arrayBuffer(), { ignoreEncryption: true, updateMetadata: false })).getPageCount() } catch { return null }
}
const errText = (e: unknown) => (e instanceof Error ? e.message : String(e))
const MIME: Record<string, string> = { pdf: 'application/pdf', dwg: 'application/acad', dxf: 'application/dxf' }
const NEW = '__new'
const CHIP_MAX = 4 // trades shown as filter chips beside "All"; the rest sit behind "More" (Hick's law)
const today = () => { const d = new Date(); return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10) } // local date, not UTC
const uniq = (list: string[]) => { const seen = new Set<string>(); return list.filter((x) => { const k = x.trim().toLowerCase(); if (!k || seen.has(k)) return false; seen.add(k); return true }) }
/** Client access as one choice: 'hidden' (staff only), '' (in the portal, released) or an invoice id (in the portal, held until paid). */
const accessOf = (d: Drawing) => !d.visible_to_client ? 'hidden' : d.locked_until_invoice ?? ''
const accessPatch = (v: string) => ({ visible_to_client: v !== 'hidden', locked_until_invoice: v && v !== 'hidden' ? v : null })
/** Same element, new shape (M4): the browser morphs the named element between the two states; instant where unsupported or reduced. */
function morph(change: () => void) {
  const doc = document as Document & { startViewTransition?: (cb: () => void) => unknown }
  if (!doc.startViewTransition || window.matchMedia('(prefers-reduced-motion: reduce)').matches) return change()
  doc.startViewTransition(() => flushSync(change))
}

const Svg = ({ children, size = 16 }: { children: React.ReactNode; size?: number }) =>
  <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{children}</svg>
const IcHidden = () => <Svg><path d="M3 3l18 18" /><path d="M10.6 6.1A9.9 9.9 0 0 1 12 6c5 0 8.5 4.2 9.5 6-.4.8-1.3 2-2.6 3.2M6.3 7.7C4.4 9 3.1 10.8 2.5 12c1 1.800 4.5 6 9.5 6 1.3 0 2.5-.3 3.6-.7" /><path d="M9.9 9.9a3 3 0 0 0 4.2 4.2" /></Svg>
const IcShown = () => <Svg><path d="M2.5 12C3.5 10.2 7 6 12 6s8.5 4.2 9.5 6c-1 1.800-4.500 6-9.500 6s-8.500-4.200-9.500-6z" /><circle cx="12" cy="12" r="3" /></Svg>
const IcLock = () => <Svg><rect x="5" y="11" width="14" height="9" rx="2" /><path d="M8 11V8a4 4 0 0 1 8 0v3" /></Svg>
const IcUp = () => <Svg size={18}><path d="M12 16V5" /><path d="M7 10l5-5 5 5" /><path d="M5 19h14" /></Svg>
const IcCheck = () => <svg className="files-check" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d="M5 12.5l4.5 4.5L19 7" /></svg>

/** Project page → Files. Drawings from every trade on the project (architecture, structural, MEP, TAS, or any trade typed in),
 *  each shown in the client portal only if staff say so; then the 3D model and renderings. Built to the app UX standard. */
export default function DrawingsTab({ projectId, phases, invoices }: { projectId: string; phases: Phase[]; invoices: Inv[] }) {
  const { profile } = useAuth()
  const list = useLoad(async () => must(await supabase.from('drawings').select('*').eq('project_id', projectId).order('issued_on', { ascending: false }).order('created_at', { ascending: false })) as Drawing[], [projectId])
  const used = useLoad(async () => ((await supabase.rpc('drawing_disciplines')).data ?? []) as string[], [])
  const [added, setAdded] = useState<string[]>([]) // trades typed in this visit, before any file carries them
  const trades = uniq([...DISCIPLINES, ...(used.data ?? []), ...(list.data ?? []).map((d) => d.discipline), ...added])

  const [f, setF] = useState(() => ({ discipline: 'Architecture', title: '', phase_id: '', issued_on: today(), access: 'hidden' }))
  const [newTrade, setNewTrade] = useState<string | null>(null) // text of the "Add a trade" box while it is open
  const [files, setFiles] = useState<File[]>([])
  const [over, setOver] = useState(false)
  const [busy, setBusy] = useState(''); const [err, setErr] = useState(''); const [done, setDone] = useState('')
  const [won, setWon] = useState(false) // the Upload button's moment of success: check drawn, button pulses
  const [fresh, setFresh] = useState<string[]>([]) // rows added in this visit wipe in
  const [show, setShow] = useState('') // trade filter on the list; '' = all
  const [ask, setAsk] = useState<{ d: Drawing; dx: number; dy: number } | null>(null) // delete confirmation, grown from its row
  const chips = useRef<HTMLDivElement>(null), wide = useRef<HTMLDivElement>(null)
  const unpaid = invoices.filter((i) => i.status === 'open' || i.status === 'draft')
  const invNum = Object.fromEntries(invoices.map((i) => [i.id, i]))
  useEffect(() => { if (!won) return; const t = setTimeout(() => setWon(false), 2400); return () => clearTimeout(t) }, [won])

  const take = (incoming: FileList | File[] | null) => {
    const all = [...(incoming ?? [])]; if (!all.length) return
    const ok = all.filter((x) => FILE_EXTS.includes(fileExt(x.name)))
    setErr(ok.length < all.length ? `Only PDF, DWG and DXF files can be added (${all.length - ok.length} skipped).` : ''); setDone(''); setWon(false)
    setFiles((cur) => [...cur, ...ok.filter((x) => !cur.some((c) => c.name === x.name && c.size === x.size))])
  }
  const commitTrade = () => {
    const t = (newTrade ?? '').trim().replace(/\s+/g, ' ').slice(0, 40)
    if (!t) return morph(() => setNewTrade(null))
    const known = trades.find((x) => x.toLowerCase() === t.toLowerCase()) ?? t
    morph(() => { setAdded((a) => uniq([...a, known])); setF((x) => ({ ...x, discipline: known })); setNewTrade(null) })
  }
  const upload = async (e: React.FormEvent) => {
    e.preventDefault(); setErr(''); setDone(''); setWon(false)
    if (newTrade !== null) return setErr('Finish adding the trade first (press Add), or cancel it.')
    if (!files.length) return setErr('Drop in or choose at least one file.')
    let sent = 0; const ids: string[] = []
    try {
      for (const file of files) {
        const label = files.length > 1 ? `Uploading ${sent + 1} of ${files.length}` : 'Uploading'
        setBusy(`${label}…`)
        const ext = fileExt(file.name), path = `${projectId}/${uid()}.${ext}`
        await bigUpload('drawings', path, new File([file], file.name, { type: MIME[ext] }), (p) => setBusy(`${label}… ${Math.round(p * 100)}%`))
        const { data, error } = await supabase.from('drawings').insert({ project_id: projectId, phase_id: f.phase_id || null, discipline: f.discipline,
          title: (files.length === 1 && f.title.trim()) || file.name.replace(/\.[a-z0-9]+$/i, ''),
          sheet_count: ext === 'pdf' ? await pageCount(file) : null, issued_on: f.issued_on, storage_path: path, uploaded_by: profile?.id, ...accessPatch(f.access) }).select('id').single()
        if (error) { await supabase.storage.from('drawings').remove([path]); throw error }
        ids.push((data as { id: string }).id); sent++
      }
      setDone(`${sent} ${sent === 1 ? 'file' : 'files'} added to ${f.discipline}: ${f.access === 'hidden' ? 'not shown to the client' : f.access ? 'in the client portal, held until paid' : 'in the client portal'}.`)
      setWon(true); setF({ ...f, title: '' }); setFiles([])
    } catch (x) { setErr(`${errText(x)}${sent ? ` (${sent} of ${files.length} were added.)` : ''}`); setFiles((cur) => cur.slice(sent)) }
    setFresh(ids); setBusy(''); list.reload(); used.reload()
  }
  const open = async (d: Drawing) => {
    const ext = fileExt(d.storage_path)
    const { data, error } = await supabase.storage.from('drawings').createSignedUrl(d.storage_path, 600, ext === 'pdf' ? undefined : { download: `${d.title}.${ext}` })
    if (error) return setErr(error.message)
    window.open(data.signedUrl, '_blank', 'noopener')
  }
  // Optimistic (P4): the row changes at once; if the save fails it goes back and says why
  const patch = async (d: Drawing, p: Partial<Drawing>) => {
    setErr(''); setFresh([])
    list.setData((cur) => cur?.map((x) => x.id === d.id ? { ...x, ...p } : x) ?? cur)
    const { error } = await supabase.from('drawings').update(p).eq('id', d.id)
    if (!error) return
    list.setData((cur) => cur?.map((x) => x.id === d.id ? d : x) ?? cur)
    setErr(`“${d.title}” wasn’t changed: ${error.message}`)
  }
  const remove = async (d: Drawing) => {
    setAsk(null); setErr(''); setFresh([])
    const before = list.data
    list.setData((cur) => cur?.filter((x) => x.id !== d.id) ?? cur)
    const { error } = await supabase.from('drawings').delete().eq('id', d.id)
    if (error) { list.setData(before); return setErr(`“${d.title}” wasn’t deleted: ${error.message}`) }
    await supabase.storage.from('drawings').remove([d.storage_path])
  }
  const askRemove = (d: Drawing) => {
    const r = document.getElementById('fr' + d.id)?.getBoundingClientRect()
    setAsk({ d, dx: r ? r.right - 30 - window.innerWidth / 2 : 0, dy: r ? r.top + r.height / 2 - window.innerHeight / 2 : 0 })
  }
  useEffect(() => {
    if (!ask) return
    const key = (e: KeyboardEvent) => { if (e.key === 'Escape') setAsk(null) }
    window.addEventListener('keydown', key); return () => window.removeEventListener('keydown', key)
  }, [ask])
  // sheets = pages in the PDF; older uploads without a count are counted once, in the background
  useEffect(() => {
    const missing = (list.data ?? []).filter((d) => d.sheet_count == null && fileExt(d.storage_path) === 'pdf')
    if (!missing.length) return
    let live = true
    ;(async () => { let any = false; for (const d of missing) {
      const { data } = await supabase.storage.from('drawings').download(d.storage_path); if (!live || !data) continue
      const n = await pageCount(data); if (n != null) { await supabase.from('drawings').update({ sheet_count: n }).eq('id', d.id); any = true }
    } if (live && any) list.reload() })()
    return () => { live = false }
  }, [list.data?.map((d) => d.id + (d.sheet_count ?? '')).join()]) // eslint-disable-line react-hooks/exhaustive-deps
  const code = (pid: string | null) => phases.find((x) => x.id === pid)?.code

  const rows = list.data ?? []
  const count = (t: string) => rows.filter((d) => d.discipline === t).length
  const present = trades.filter((t) => count(t) > 0).sort((a, b) => count(b) - count(a))
  const filter = present.includes(show) ? show : ''
  const shown = filter ? rows.filter((d) => d.discipline === filter) : rows
  const chipTrades = present.slice(0, CHIP_MAX), moreTrades = present.slice(CHIP_MAX)
  useRubberBand(chips, present.length > 1)
  useRubberBand(wide)
  return (
    <div className="stack">
      <form onSubmit={upload} className="card pad stack" aria-label="Add project files">
        <h2>Add files</h2>
        <div className={`filedrop${over ? ' over' : ''}`}
          onDragOver={(e) => { e.preventDefault(); setOver(true) }} onDragLeave={() => setOver(false)}
          onDrop={(e) => { e.preventDefault(); setOver(false); take(e.dataTransfer.files) }}>
          <input id="d-f" className="sr" type="file" multiple accept=".pdf,.dwg,.dxf,application/pdf" onChange={(e) => { take(e.target.files); e.target.value = '' }} />
          <label htmlFor="d-f"><strong>Drop drawings here</strong> or <span className="filedrop-link">choose files</span><span className="muted"> · PDF, DWG or DXF, several at once</span></label>
          {files.length > 0 && <ul className="filedrop-list" aria-label="Files to add">{files.map((x, i) => <li key={x.name + x.size} style={{ '--i': Math.min(i, 6) } as React.CSSProperties}>
            <span>{x.name}</span><span className="muted">{(x.size / 1048576).toFixed(1)} MB</span>
            <button type="button" className="filedrop-x" aria-label={`Remove ${x.name}`} disabled={!!busy} onClick={() => setFiles(files.filter((_, j) => j !== i))}>×</button></li>)}</ul>}
        </div>
        <div className="files-grid">
          <div><label className="l" htmlFor="d-d">Trade</label>
            <div className="trade-field">{newTrade === null
              ? <select id="d-d" className="input" value={f.discipline} onChange={(e) => e.target.value === NEW ? morph(() => setNewTrade('')) : setF({ ...f, discipline: e.target.value })}>
                  {trades.map((t) => <option key={t}>{t}</option>)}<option value={NEW}>+ Add a trade…</option></select>
              : <div className="row" style={{ gap: 6, flexWrap: 'nowrap' }}>
                  <input id="d-d" className="input" autoFocus maxLength={40} placeholder="e.g. Fire Protection" value={newTrade} onChange={(e) => setNewTrade(e.target.value)}
                    onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); commitTrade() } if (e.key === 'Escape') morph(() => setNewTrade(null)) }} />
                  <button type="button" className="btn" onClick={commitTrade}>Add</button>
                  <button type="button" className="btn secondary files-sq" aria-label="Cancel adding a trade" onClick={() => morph(() => setNewTrade(null))}>×</button></div>}</div>
          </div>
          <div><label className="l" htmlFor="d-ph">Phase</label><select id="d-ph" className="input" value={f.phase_id} onChange={(e) => setF({ ...f, phase_id: e.target.value })}><option value="">—</option>{phases.map((p) => <option key={p.id} value={p.id}>{p.code} · {phaseLabel(p)}</option>)}</select></div>
          <div><label className="l" htmlFor="d-i">Issued</label><input id="d-i" type="date" className="input" value={f.issued_on} onChange={(e) => setF({ ...f, issued_on: e.target.value })} /></div>
        </div>
        <div className="files-grid two">
          <div><label className="l" htmlFor="d-t">Title</label><input id="d-t" className="input" value={files.length > 1 ? '' : f.title} disabled={files.length > 1}
            placeholder={files.length > 1 ? 'Each file keeps its own name' : 'e.g. 100% CD set (blank = file name)'} onChange={(e) => setF({ ...f, title: e.target.value })} /></div>
          <div><label className="l" htmlFor="d-l">Client portal</label><select id="d-l" className="input" value={f.access} onChange={(e) => setF({ ...f, access: e.target.value })}>
            <option value="hidden">Not shown to the client</option><option value="">Show in the client portal</option>
            {unpaid.map((i) => <option key={i.id} value={i.id}>Show, locked until invoice {i.number} ({money(i.total)}) is paid</option>)}</select></div>
        </div>
        {err && <p className="err" role="alert">{err}</p>}
        <div className="row" style={{ gap: 12 }}>
          <button className={`btn files-up${won ? ' won ux-pulse' : ''}`} disabled={!!busy}>
            <span className="xfi" data-show={won ? 'ok' : 'up'}><span data-i="up"><IcUp /></span><span data-i="ok">{won && <IcCheck />}</span></span>
            {busy || (won ? 'Added' : files.length > 1 ? `Upload ${files.length} files` : 'Upload')}</button>
          {done && <span className="files-done" role="status">{done}</span>}</div>
      </form>
      <section className="card" aria-label="Project files">
        {present.length > 1 && <div className="disc-scroll" ref={chips}><div className="disc-chips" role="tablist" aria-label="Show files by trade">
          <button type="button" role="tab" aria-selected={!filter} onClick={() => setShow('')}>All <span>{rows.length}</span></button>
          {chipTrades.map((t) => <button key={t} type="button" role="tab" aria-selected={filter === t} onClick={() => setShow(t)}>{t} <span>{count(t)}</span></button>)}
          {moreTrades.length > 0 && <><label className="sr" htmlFor="disc-more">More trades</label>
            <select id="disc-more" className={`disc-more${moreTrades.includes(filter) ? ' on' : ''}`} value={moreTrades.includes(filter) ? filter : ''} onChange={(e) => setShow(e.target.value)}>
              <option value="">More ({moreTrades.length})</option>{moreTrades.map((t) => <option key={t} value={t}>{t} ({count(t)})</option>)}</select></>}
        </div></div>}
        <div className="files-wide" ref={wide}>
        <table className="table files-table" style={{ minWidth: 750 }}>
          <thead><tr><th>File</th><th>Trade</th><th>Phase</th><th className="r">Sheets</th><th>Issued</th><th>Client portal</th><th></th></tr></thead>
          <tbody>
            {list.data === null && !list.error && [0, 1, 2].map((i) => <tr key={i} aria-hidden="true"><td colSpan={7}><span className="files-skel" style={{ width: `${62 - i * 14}%` }} /></td></tr>)}
            {shown.map((d) => { const inv = d.locked_until_invoice ? invNum[d.locked_until_invoice] : null; const locked = d.visible_to_client && inv && inv.status !== 'paid'; const ext = fileExt(d.storage_path)
              const state = !d.visible_to_client ? 'hidden' : locked ? 'lock' : 'shown'; const nth = fresh.indexOf(d.id)
              return <tr key={d.id} id={'fr' + d.id} className={nth >= 0 ? 'files-new' : undefined} style={nth >= 0 ? { '--i': Math.min(nth, 6) } as React.CSSProperties : undefined}>
                <td><button className="linkbtn files-open" onClick={() => open(d)}>{d.title}</button>{ext !== 'pdf' && <span className="pill" style={{ marginLeft: 8 }}>{ext.toUpperCase()}</span>}</td>
                <td><label className="sr" htmlFor={'dc' + d.id}>Trade for {d.title}</label><select id={'dc' + d.id} className="input files-sel" value={d.discipline} onChange={(e) => patch(d, { discipline: e.target.value })}>
                  {trades.map((t) => <option key={t}>{t}</option>)}</select></td>
                <td>{code(d.phase_id) ?? '—'}</td><td className="r num">{d.sheet_count ?? '—'}</td><td>{fmtDate(d.issued_on)}</td>
                <td><div className={`files-access ${state}`}>
                  <span className="xfi" data-show={state}><span data-i="hidden"><IcHidden /></span><span data-i="shown"><IcShown /></span><span data-i="lock"><IcLock /></span></span>
                  <label className="sr" htmlFor={'lk' + d.id}>Client portal access for {d.title}</label><select id={'lk' + d.id} className="input files-sel" value={accessOf(d)} onChange={(e) => patch(d, accessPatch(e.target.value))}>
                  <option value="hidden">Not shown</option><option value="">Shown, released</option>
                  {invoices.map((i) => <option key={i.id} value={i.id}>{i.status === 'paid' ? `Shown, released (${i.number} paid)` : `Shown, locked until ${i.number} is paid`}</option>)}</select></div></td>
                <td><RowMenu label={`Actions for ${d.title}`} items={[{ label: 'Delete', danger: true, onSelect: () => askRemove(d) }]} /></td></tr> })}
            {list.error && <tr><td colSpan={7} className="err" style={{ padding: 24 }}>{list.error}</td></tr>}
            {list.data?.length === 0 && <tr><td colSpan={7} className="muted" style={{ textAlign: 'center', padding: 24 }}><em>No files yet. Add the architectural set, then the consultants’ drawings as they come in.</em></td></tr>}
          </tbody>
        </table>
        </div>
      </section>
      {ask && <div className="cs-modal files-stage" role="dialog" aria-modal="true" aria-labelledby="fdel-h" onMouseDown={(e) => { if (e.target === e.currentTarget) setAsk(null) }}>
        <div className="cs-modal-box card pad stack files-ask" style={{ transformOrigin: `calc(50% + ${ask.dx}px) calc(50% + ${ask.dy}px)` }}>
          <h2 id="fdel-h" style={{ margin: 0 }}>Delete “{ask.d.title}”?</h2>
          <p style={{ margin: 0 }}>{ask.d.visible_to_client ? 'The client can no longer open it. ' : ''}The file is removed from the project and can’t be brought back.</p>
          <div className="row" style={{ gap: 10, justifyContent: 'flex-end' }}>
            <button type="button" className="btn secondary" autoFocus onClick={() => setAsk(null)}>Keep it</button>
            <button type="button" className="btn files-del" onClick={() => remove(ask.d)}>Delete file</button></div>
        </div></div>}
      <ModelUpload projectId={projectId} />
      <RenderingsUpload projectId={projectId} />
    </div>
  )
}
