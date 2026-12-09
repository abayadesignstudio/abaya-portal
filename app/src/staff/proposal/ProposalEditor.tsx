// Proposal editor: US Letter pages with freely positioned blocks (text, images, boxes), like a page-layout document.
// Made from an agreement draft (seed.ts); every block, figures included, can be edited, moved and resized.
// Snaps to an 8 px grid and to the page margins and centre. Prints one page per sheet; images carry no transparency,
// so PDFs look the same in every viewer.
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import '@fontsource/eb-garamond/400.css'
import '@fontsource/eb-garamond/400-italic.css'
import '@fontsource/eb-garamond/600-italic.css'
import '@fontsource/eb-garamond/700.css'
import '@fontsource/lato/400.css'
import '@fontsource/lato/700.css'
import { supabase } from '../../lib/supabase'
import type { DocState } from '../../lib/agreementTemplate'
import crestUrl from '../../assets/abaya-crest-navy-solid.png'
import { type Block, type Page, PAGE_W, PAGE_H, MARGIN, GRID, NAVY, INK, GOLD, PARCHMENT, IVORY, uid, seedPages, fill } from './seed'
import './proposal.css'

type Ag = { id: string; title: string; status: string; project_id: string | null; doc: DocState; projects: { number: string; name: string } | null }
type Row = { id: string; title: string; pages: Page[]; is_template: boolean }
const SNAP = 6 // px: how close to a margin or the centre line before it snaps

const snapX = (x: number, w: number) => {
  const cands = [MARGIN, PAGE_W - MARGIN - w, PAGE_W / 2 - w / 2, 0, PAGE_W - w]
  for (const c of cands) if (Math.abs(x - c) <= SNAP) return c
  return Math.round(x / GRID) * GRID
}
const snapY = (y: number, h: number) => {
  for (const c of [MARGIN, PAGE_H - MARGIN - h, 0, PAGE_H - h]) if (Math.abs(y - c) <= SNAP) return c
  return Math.round(y / GRID) * GRID
}
const clamp = (v: number, lo: number, hi: number) => Math.max(lo, Math.min(hi, v))

/** Bake a fade toward a colour into an image (no transparency in the result), as JPEG. */
async function bakeImage(file: File, fadePct: number, tint: string): Promise<Blob> {
  const img = await createImageBitmap(file)
  const max = 2200, s = Math.min(1, max / Math.max(img.width, img.height))
  const c = document.createElement('canvas'); c.width = Math.round(img.width * s); c.height = Math.round(img.height * s)
  const g = c.getContext('2d')!
  g.drawImage(img, 0, 0, c.width, c.height)
  if (fadePct > 0) { g.globalAlpha = fadePct / 100; g.fillStyle = tint; g.fillRect(0, 0, c.width, c.height); g.globalAlpha = 1 }
  return await new Promise((r) => c.toBlob((b) => r(b!), 'image/jpeg', 0.88))
}

export default function ProposalEditor() {
  const { id } = useParams() // agreement id
  const [ag, setAg] = useState<Ag | null>(null)
  const [row, setRow] = useState<Row | null>(null)
  const [templates, setTemplates] = useState<{ id: string; title: string; pages: Page[] }[]>([])
  const [err, setErr] = useState('')
  const [saved, setSaved] = useState<'saved' | 'saving' | 'unsaved'>('saved')
  const [sel, setSel] = useState<string | null>(null)
  const [editing, setEditing] = useState<string | null>(null)
  const [zoom, setZoom] = useState(1)
  const [fade, setFade] = useState(45)
  const hist = useRef<{ past: Page[][]; future: Page[][] }>({ past: [], future: [] })
  const saveTimer = useRef<number | undefined>(undefined)
  const pages = row?.pages ?? []

  // ---- load
  useEffect(() => {
    if (!id) return
    ;(async () => {
      const a = await supabase.from('agreements').select('id, title, status, project_id, doc, projects(number, name)').eq('id', id).single()
      if (a.error) return setErr(a.error.message)
      setAg(a.data as unknown as Ag)
      const p = await supabase.from('proposals').select('id, title, pages, is_template').eq('agreement_id', id).eq('is_template', false).order('created_at', { ascending: false }).limit(1)
      if (p.error) return setErr(p.error.message)
      if (p.data?.[0]) setRow(p.data[0] as Row)
      const t = await supabase.from('proposals').select('id, title, pages').eq('is_template', true).order('title')
      if (!t.error) setTemplates((t.data ?? []) as { id: string; title: string; pages: Page[] }[])
    })()
  }, [id])

  // fit the page to the window width
  useLayoutEffect(() => {
    const fit = () => setZoom(clamp((window.innerWidth - 48) / PAGE_W, 0.35, 1))
    fit(); window.addEventListener('resize', fit); return () => window.removeEventListener('resize', fit)
  }, [])

  // ---- persistence
  const persist = useCallback((r: Row) => {
    setSaved('unsaved'); window.clearTimeout(saveTimer.current)
    saveTimer.current = window.setTimeout(async () => {
      setSaved('saving')
      const { error } = await supabase.from('proposals').update({ pages: r.pages, title: r.title, updated_at: new Date().toISOString() }).eq('id', r.id)
      if (error) { setErr(`Couldn’t save: ${error.message}`); setSaved('unsaved') } else setSaved('saved')
    }, 700)
  }, [])
  const setPages = useCallback((next: Page[] | ((p: Page[]) => Page[]), record = true) => {
    setRow((r) => {
      if (!r) return r
      const np = typeof next === 'function' ? next(r.pages) : next
      if (record) { hist.current.past.push(r.pages); if (hist.current.past.length > 60) hist.current.past.shift(); hist.current.future = [] }
      const nr = { ...r, pages: np }; persist(nr); return nr
    })
  }, [persist])
  const undo = () => { const h = hist.current; const prev = h.past.pop(); if (!prev || !row) return; h.future.push(row.pages); setPages(prev, false) }
  const redo = () => { const h = hist.current; const nx = h.future.pop(); if (!nx || !row) return; h.past.push(row.pages); setPages(nx, false) }

  const project = ag?.projects ?? null
  const create = async (tpl?: { title: string; pages: Page[] }) => {
    if (!ag) return
    const base = tpl ? fill(structuredClone(tpl.pages).map((pg) => ({ ...pg, id: uid(), blocks: pg.blocks.map((b) => ({ ...b, id: uid() })) })), ag.doc, project) : seedPages(ag.doc, project)
    const { data, error } = await supabase.from('proposals').insert({ agreement_id: ag.id, project_id: ag.project_id, title: `${ag.doc.v.projName || 'Project'} — Proposal`, pages: base }).select('id, title, pages, is_template').single()
    if (error) return setErr(error.message)
    needsTidy.current = true
    setRow(data as Row)
  }
  const needsTidy = useRef(false)
  useEffect(() => {
    if (!needsTidy.current || !row) return
    needsTidy.current = false
    // after the first paint, stack each page's text so nothing overlaps (real heights are known only once rendered)
    requestAnimationFrame(() => requestAnimationFrame(() => setPages((ps) => ps.map((pg) => tidyPage(pg)), false)))
  }, [row]) // eslint-disable-line react-hooks/exhaustive-deps

  // ---- block operations
  const find = (bid: string | null) => { for (const [pi, pg] of pages.entries()) { const b = pg.blocks.find((x) => x.id === bid); if (b) return { pi, b } } return null }
  const current = find(sel)
  const patch = (bid: string, p: Partial<Block>, record = true) => setPages((ps) => ps.map((pg) => ({ ...pg, blocks: pg.blocks.map((b) => (b.id === bid ? { ...b, ...p } : b)) })), record)
  const add = (pi: number, b: Omit<Block, 'id' | 'z'>) => {
    const z = Math.max(0, ...pages[pi].blocks.map((x) => x.z)) + 1, nb = { ...b, id: uid(), z } as Block
    setPages((ps) => ps.map((pg, i) => (i === pi ? { ...pg, blocks: [...pg.blocks, nb] } : pg))); setSel(nb.id)
  }
  const remove = (bid: string) => { setPages((ps) => ps.map((pg) => ({ ...pg, blocks: pg.blocks.filter((b) => b.id !== bid) }))); setSel(null); setEditing(null) }
  const duplicate = (bid: string) => { const f = find(bid); if (f) add(f.pi, { ...f.b, x: f.b.x + 16, y: f.b.y + 16, bind: undefined }) }
  const layer = (bid: string, dir: 1 | -1) => { const f = find(bid); if (!f) return; const zs = pages[f.pi].blocks.map((b) => b.z); patch(bid, { z: dir > 0 ? Math.max(...zs) + 1 : Math.min(...zs) - 1 }) }
  const movePage = (bid: string, dir: 1 | -1) => {
    const f = find(bid); if (!f) return; const to = f.pi + dir; if (to < 0 || to >= pages.length) return
    setPages((ps) => ps.map((pg, i) => (i === f.pi ? { ...pg, blocks: pg.blocks.filter((b) => b.id !== bid) } : i === to ? { ...pg, blocks: [...pg.blocks, f.b] } : pg)))
  }
  const addPage = (after: number) => setPages((ps) => [...ps.slice(0, after + 1), { id: uid(), blocks: [] }, ...ps.slice(after + 1)])
  const deletePage = (pi: number) => { if (pages.length > 1 && confirm(`Delete page ${pi + 1} and everything on it?`)) setPages((ps) => ps.filter((_, i) => i !== pi)) }
  /** stack a page's blocks top to bottom so none overlap (keeps their order and left/width) */
  const tidy = (pi: number) => setPages((ps) => ps.map((pg, i) => (i === pi ? tidyPage(pg) : pg)))
  const refresh = () => {
    if (!ag || !confirm('Refill the blocks that came from the agreement (fees, scope, payments, cover)? Your edits in those blocks are replaced; their positions stay. Undo restores them.')) return
    setPages((ps) => fill(ps, ag.doc, project))
  }
  const saveTemplate = async () => {
    if (!row) return
    const title = prompt('Name this template', 'Standard proposal'); if (!title) return
    const { error } = await supabase.from('proposals').insert({ title, is_template: true, pages: row.pages })
    if (error) setErr(error.message); else alert(`Saved “${title}”. New proposals can start from it.`)
  }

  // ---- images
  const fileIn = useRef<HTMLInputElement>(null)
  const pending = useRef<{ pi: number; bid?: string } | null>(null)
  const pickImage = (pi: number, bid?: string) => { pending.current = { pi, bid }; fileIn.current?.click() }
  const onFile = async (f: File | undefined) => {
    const t = pending.current; if (!f || !t || !row) return
    try {
      const blob = await bakeImage(f, fade, PARCHMENT)
      const path = `${row.id}/${uid()}.jpg`
      const { error } = await supabase.storage.from('proposal-media').upload(path, blob, { contentType: 'image/jpeg' })
      if (error) throw error
      if (t.bid) patch(t.bid, { src: path })
      else add(t.pi, { kind: 'image', x: MARGIN, y: MARGIN * 2, w: 320, h: 220, src: path })
    } catch (e) { setErr(`Couldn’t add the image: ${(e as Error).message}`) }
  }
  const [urls, setUrls] = useState<Record<string, string>>({})
  const paths = useMemo(() => [...new Set(pages.flatMap((p) => p.blocks).map((b) => b.src).filter((s): s is string => !!s && !s.startsWith('asset:')))], [pages])
  useEffect(() => {
    const missing = paths.filter((p) => !urls[p]); if (!missing.length) return
    supabase.storage.from('proposal-media').createSignedUrls(missing, 3600).then(({ data }) => {
      if (data) setUrls((u) => ({ ...u, ...Object.fromEntries(data.filter((d) => d.signedUrl && d.path).map((d) => [d.path as string, d.signedUrl as string])) }))
    })
  }, [paths]) // eslint-disable-line react-hooks/exhaustive-deps
  const srcOf = (s?: string) => (s === 'asset:crest' ? crestUrl : s ? urls[s] : undefined)

  // ---- pointer: move and resize
  const drag = useRef<{ bid: string; mode: 'move' | 'r' | 'b' | 'rb'; sx: number; sy: number; b: Block; moved: boolean } | null>(null)
  const startDrag = (e: React.PointerEvent, b: Block, mode: 'move' | 'r' | 'b' | 'rb') => {
    if (editing === b.id && mode === 'move') return
    e.stopPropagation(); setSel(b.id)
    if (b.locked) return
    ;(e.currentTarget as HTMLElement).setPointerCapture(e.pointerId)
    drag.current = { bid: b.id, mode, sx: e.clientX, sy: e.clientY, b, moved: false }
  }
  const onMove = (e: React.PointerEvent) => {
    const d = drag.current; if (!d) return
    const dx = (e.clientX - d.sx) / zoom, dy = (e.clientY - d.sy) / zoom
    if (!d.moved && Math.abs(dx) + Math.abs(dy) < 3) return
    if (!d.moved) { hist.current.past.push(pages); hist.current.future = []; d.moved = true }
    const b = d.b
    if (d.mode === 'move') patch(d.bid, { x: clamp(snapX(b.x + dx, b.w), -b.w + 24, PAGE_W - 24), y: clamp(snapY(b.y + dy, b.h), -b.h + 24, PAGE_H - 24) }, false)
    else patch(d.bid, { ...(d.mode !== 'b' ? { w: Math.max(GRID * 3, Math.round((b.w + dx) / GRID) * GRID) } : {}), ...(d.mode !== 'r' ? { h: Math.max(GRID, Math.round((b.h + dy) / GRID) * GRID) } : {}) }, false)
  }
  const endDrag = () => { drag.current = null }

  // ---- keyboard
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const mod = e.metaKey || e.ctrlKey
      if (editing) { if (e.key === 'Escape') setEditing(null); return }
      if (mod && e.key.toLowerCase() === 'z') { e.preventDefault(); if (e.shiftKey) redo(); else undo(); return }
      if (!sel || (e.target as HTMLElement).closest('input, select, textarea')) return
      if (e.key === 'Delete' || e.key === 'Backspace') { e.preventDefault(); remove(sel) }
      else if (mod && e.key.toLowerCase() === 'd') { e.preventDefault(); duplicate(sel) }
      else if (e.key.startsWith('Arrow')) {
        e.preventDefault(); const f = find(sel); if (!f || f.b.locked) return
        const s = e.shiftKey ? GRID : 1
        patch(sel, { x: f.b.x + (e.key === 'ArrowLeft' ? -s : e.key === 'ArrowRight' ? s : 0), y: f.b.y + (e.key === 'ArrowUp' ? -s : e.key === 'ArrowDown' ? s : 0) })
      } else if (e.key === 'Escape') setSel(null)
    }
    window.addEventListener('keydown', onKey); return () => window.removeEventListener('keydown', onKey)
  })

  const exec = (cmd: string, val?: string) => { document.execCommand(cmd, false, val) }
  const b = current?.b

  if (err && !ag) return <div className="pp-wrap"><p className="err">{err}</p></div>
  if (!ag) return <div className="pp-wrap"><p className="muted">Loading…</p></div>
  if (!row) return (
    <div className="pp-wrap pp-start">
      <Link to={`/proposals/${ag.id}`} className="linkbtn">← Back to the agreement</Link>
      <h1>Proposal for {ag.doc.v.projName || ag.title}</h1>
      <p className="muted">A proposal is a page layout you can rearrange freely. It starts filled from this agreement draft; everything on it stays editable.</p>
      {err && <p className="err">{err}</p>}
      <div className="pp-choices">
        <button type="button" className="btn" onClick={() => create()}>Start from the standard layout</button>
        {templates.map((t) => <button key={t.id} type="button" className="btn secondary" onClick={() => create(t)}>Start from “{t.title}”</button>)}
      </div>
    </div>
  )

  return (
    <div className="pp-wrap" onPointerDown={() => { setSel(null); setEditing(null) }}>
      <div className="pp-bar" onPointerDown={(e) => e.stopPropagation()}>
        <Link to={`/proposals/${ag.id}`} className="linkbtn">← Agreement</Link>
        <input className="pp-title" value={row.title} aria-label="Proposal title" onChange={(e) => { const nr = { ...row, title: e.target.value }; setRow(nr); persist(nr) }} />
        <span className={`pp-saved ${saved}`}>{saved === 'saved' ? 'Saved' : saved === 'saving' ? 'Saving…' : 'Unsaved'}</span>
        <span className="pp-gap" />
        <button type="button" className="btn small secondary" onClick={undo} title="Undo (Ctrl+Z)">Undo</button>
        <button type="button" className="btn small secondary" onClick={redo} title="Redo (Ctrl+Shift+Z)">Redo</button>
        <button type="button" className="btn small secondary" onClick={refresh} title="Refill the blocks that came from the agreement">Refresh from agreement</button>
        <button type="button" className="btn small secondary" onClick={saveTemplate}>Save as template</button>
        <button type="button" className="btn small" onClick={() => { setSel(null); setEditing(null); setTimeout(() => window.print(), 50) }}>Print / PDF</button>
        <label className="pp-zoom">Zoom <input type="range" min={35} max={150} value={Math.round(zoom * 100)} onChange={(e) => setZoom(+e.target.value / 100)} /></label>
      </div>
      {err && <p className="err pp-err">{err} <button type="button" className="linkbtn" onClick={() => setErr('')}>Dismiss</button></p>}

      {b && (
        <div className="pp-props" onPointerDown={(e) => e.stopPropagation()}>
          {b.kind === 'text' && <>
            <select aria-label="Font" onChange={(e) => exec('fontName', e.target.value)} defaultValue=""><option value="" disabled>Font</option><option value="EB Garamond">Garamond</option><option value="Lato">Lato</option></select>
            <select aria-label="Size" onChange={(e) => exec('fontSize', e.target.value)} defaultValue=""><option value="" disabled>Size</option>{[['1', '8 pt'], ['2', '10 pt'], ['3', '12 pt'], ['4', '14 pt'], ['5', '18 pt'], ['6', '24 pt'], ['7', '36 pt']].map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select>
            <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => exec('bold')} aria-label="Bold"><b>B</b></button>
            <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => exec('italic')} aria-label="Italic"><i>I</i></button>
            <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => exec('justifyLeft')}>Left</button>
            <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => exec('justifyCenter')}>Centre</button>
            <button type="button" onMouseDown={(e) => e.preventDefault()} onClick={() => exec('insertUnorderedList')}>• List</button>
            {[NAVY, INK, GOLD, '#ffffff'].map((c) => <button key={c} type="button" className="pp-sw" style={{ background: c }} aria-label={`Text colour ${c}`} onMouseDown={(e) => e.preventDefault()} onClick={() => exec('foreColor', c)} />)}
            <span className="pp-sep" />
          </>}
          {b.kind !== 'image' && <label>Fill <select value={b.fill ?? ''} onChange={(e) => patch(b.id, { fill: e.target.value || undefined })}>
            <option value="">None</option><option value="#ffffff">White</option><option value={IVORY}>Ivory</option><option value={PARCHMENT}>Parchment</option><option value={NAVY}>Navy</option></select></label>}
          <label>Border <select value={b.borderW ? `${b.borderW}|${b.border}` : ''} onChange={(e) => { const [w, c] = e.target.value.split('|'); patch(b.id, w ? { borderW: +w, border: c } : { borderW: 0, border: undefined }) }}>
            <option value="">None</option><option value={`1|#d3d7d7`}>Hairline</option><option value={`2|${NAVY}`}>Navy 2</option><option value={`4|${NAVY}`}>Navy 4</option></select></label>
          {b.kind === 'image' && <><button type="button" onClick={() => pickImage(current!.pi, b.id)}>Replace image…</button>
            <label title="Fades the next image you add toward parchment; baked into the image">Fade {fade}% <input type="range" min={0} max={80} value={fade} onChange={(e) => setFade(+e.target.value)} /></label></>}
          <span className="pp-sep" />
          <button type="button" onClick={() => layer(b.id, 1)}>Bring front</button>
          <button type="button" onClick={() => layer(b.id, -1)}>Send back</button>
          <button type="button" onClick={() => movePage(b.id, -1)}>↑ Page</button>
          <button type="button" onClick={() => movePage(b.id, 1)}>↓ Page</button>
          <button type="button" onClick={() => duplicate(b.id)}>Duplicate</button>
          <button type="button" aria-pressed={!!b.locked} onClick={() => patch(b.id, { locked: !b.locked })}>{b.locked ? 'Unlock' : 'Lock'}</button>
          <button type="button" className="danger" onClick={() => remove(b.id)}>Delete</button>
          <span className="pp-pos">x {b.x} · y {b.y} · {b.w}×{b.h}</span>
        </div>
      )}

      <input ref={fileIn} type="file" accept="image/*" hidden onChange={(e) => { onFile(e.target.files?.[0]); e.target.value = '' }} />
      <div className="pp-pages" onPointerMove={onMove} onPointerUp={endDrag} onPointerCancel={endDrag}>
        {pages.map((pg, pi) => (
          <div key={pg.id} className="pp-pagewrap" style={{ width: PAGE_W * zoom }}>
            <div className="pp-pagebar" onPointerDown={(e) => e.stopPropagation()}>
              <span>Page {pi + 1} of {pages.length}</span>
              <button type="button" onClick={() => add(pi, { kind: 'text', x: MARGIN, y: MARGIN * 2, w: 320, h: 40, html: `<p style="margin:0;font-family:'EB Garamond';font-size:12pt;color:${INK}">New text</p>` })}>+ Text</button>
              <button type="button" onClick={() => pickImage(pi)}>+ Image</button>
              <button type="button" onClick={() => add(pi, { kind: 'box', x: MARGIN, y: MARGIN * 2, w: 240, h: 120, fill: PARCHMENT })}>+ Box</button>
              <button type="button" onClick={() => add(pi, { kind: 'image', x: PAGE_W / 2 - 44, y: MARGIN, w: 88, h: 88, src: 'asset:crest' })}>+ Crest</button>
              <button type="button" onClick={() => tidy(pi)} title="Stack text blocks so none overlap">Tidy</button>
              <button type="button" onClick={() => addPage(pi)}>+ Page after</button>
              {pages.length > 1 && <button type="button" className="danger" onClick={() => deletePage(pi)}>Delete page</button>}
            </div>
            <div className="pp-scale" style={{ width: PAGE_W * zoom, height: PAGE_H * zoom }}>
              <div className="pp-page" data-page={pg.id} style={{ transform: `scale(${zoom})` }}>
                <div className="pp-guides" aria-hidden="true" />
                {[...pg.blocks].sort((a, c) => a.z - c.z).map((bl) => (
                  <BlockView key={bl.id} b={bl} selected={sel === bl.id} editing={editing === bl.id} src={srcOf(bl.src)}
                    onDown={(e) => startDrag(e, bl, 'move')} onHandle={(e, m) => startDrag(e, bl, m)}
                    onEdit={() => { if (bl.kind === 'text' && !bl.locked) { setSel(bl.id); setEditing(bl.id) } else if (bl.kind === 'image' && !bl.src) pickImage(pi, bl.id) }}
                    onCommit={(html) => { if (html !== bl.html) patch(bl.id, { html }) }} />
                ))}
              </div>
            </div>
          </div>
        ))}
      </div>
    </div>
  )
}

/** Stack a page's text blocks top to bottom so none overlap (keeps their order, left and width), using rendered heights. */
function tidyPage(pg: Page): Page {
  const host = document.querySelector(`[data-page="${pg.id}"]`)
  const height = (b: Block) => (host?.querySelector(`[data-block="${b.id}"]`) as HTMLElement | null)?.offsetHeight ?? b.h
  const flow = pg.blocks.filter((b) => b.kind === 'text').sort((a, b) => a.y - b.y)
  const placed: Block[] = []
  for (const b of flow) {
    const over = placed.filter((p) => p.x < b.x + b.w && b.x < p.x + p.w)
    const top = Math.max(b.y, ...over.map((p) => p.y + height(p) + 16))
    placed.push({ ...b, y: Math.round(top / GRID) * GRID })
  }
  const by = new Map(placed.map((b) => [b.id, b]))
  return { ...pg, blocks: pg.blocks.map((b) => by.get(b.id) ?? b) }
}

function BlockView({ b, selected, editing, src, onDown, onHandle, onEdit, onCommit }: {
  b: Block; selected: boolean; editing: boolean; src?: string
  onDown: (e: React.PointerEvent) => void; onHandle: (e: React.PointerEvent, m: 'r' | 'b' | 'rb') => void
  onEdit: () => void; onCommit: (html: string) => void
}) {
  const ref = useRef<HTMLDivElement>(null)
  // set the HTML from state only when not typing in it, so the caret isn't reset
  useLayoutEffect(() => { if (ref.current && !editing && ref.current.innerHTML !== (b.html ?? '')) ref.current.innerHTML = b.html ?? '' }, [b.html, editing])
  useEffect(() => { if (editing) ref.current?.focus() }, [editing])
  const style: React.CSSProperties = {
    left: b.x, top: b.y, width: b.w, zIndex: b.z,
    ...(b.kind === 'text' ? { minHeight: b.h } : { height: b.h }),
    background: b.fill, border: b.borderW ? `${b.borderW}px solid ${b.border}` : undefined,
    padding: b.kind === 'text' && (b.fill || b.borderW) ? 14 : undefined,
  }
  return (
    <div className={`pp-block k-${b.kind}${selected ? ' sel' : ''}${editing ? ' editing' : ''}${b.locked ? ' locked' : ''}`} data-block={b.id} style={style}
      onPointerDown={(e) => { e.stopPropagation(); onDown(e) }} onDoubleClick={(e) => { e.stopPropagation(); onEdit() }}>
      {b.kind === 'text' && <div ref={ref} className="pp-text" contentEditable={editing} suppressContentEditableWarning
        onBlur={(e) => onCommit((e.currentTarget as HTMLDivElement).innerHTML)} />}
      {b.kind === 'image' && (src ? <img src={src} alt="" draggable={false} /> : <div className="pp-imgph"><span>Double-click to add an image</span></div>)}
      {selected && !b.locked && <>
        <span className="pp-h r" onPointerDown={(e) => onHandle(e, 'r')} />
        <span className="pp-h b" onPointerDown={(e) => onHandle(e, 'b')} />
        <span className="pp-h rb" onPointerDown={(e) => onHandle(e, 'rb')} />
      </>}
    </div>
  )
}
